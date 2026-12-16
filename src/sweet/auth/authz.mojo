"""Unified authorization core: typed relations, rewrite rules, Kleene
three-valued evaluation to a least fixed point, and sound filter plans
(AUTH-11..14, design §5/§7/§9).

Design choices (bounded core):

- Rules and filter expressions are *flat node tables* (tagged structs with
  child indices), never recursive payloads or per-request parsed text.
- Evaluation is semi-naive LFP over runtime facts
  ``(view, resource, subject)``: facts are collected breadth-first, grouped
  into SCCs, and each SCC is iterated from bottom (False) to its fixed
  point -- deps-first across SCCs -- *before* any fact in it is read across
  a negative-polarity boundary. No in-progress DFS assumption is ever
  memoized, so results are evaluation-order independent by construction.
- Negative static cycles (``Difference.subtract`` / ``Not.child`` edges)
  are rejected at ``freeze()`` with SW511; evaluation re-checks for a
  negative edge inside a runtime SCC and fails closed (Unknown) if one
  somehow appears.
- Predicates read attributes of the *root* resource only; subgoals on
  other resources (TTU/userset expansion) see Unknown for resource
  predicates (fail-closed direction).
- Tenant is a mandatory query component: every tuple lookup filters on
  it, so a same-type/same-ID object in another tenant can never match.
"""

# --------------------------------------------------------------------------
# Three-valued Kleene truth (design §5.6)
# --------------------------------------------------------------------------


@fieldwise_init
struct TriValue(ImplicitlyCopyable, Equatable):
    var code: UInt8  # 0=False, 1=Unknown, 2=True

    comptime FALSE = TriValue(0)
    comptime UNKNOWN = TriValue(1)
    comptime TRUE = TriValue(2)

    def is_true(self) -> Bool:
        return self.code == 2

    def is_false(self) -> Bool:
        return self.code == 0

    def __eq__(self, other: Self) -> Bool:
        return self.code == other.code


def tri_and(a: TriValue, b: TriValue) -> TriValue:
    if a.is_false() or b.is_false():
        return TriValue.FALSE
    if a.is_true() and b.is_true():
        return TriValue.TRUE
    return TriValue.UNKNOWN


def tri_or(a: TriValue, b: TriValue) -> TriValue:
    if a.is_true() or b.is_true():
        return TriValue.TRUE
    if a.is_false() and b.is_false():
        return TriValue.FALSE
    return TriValue.UNKNOWN


def tri_not(a: TriValue) -> TriValue:
    if a.is_true():
        return TriValue.FALSE
    if a.is_false():
        return TriValue.TRUE
    return TriValue.UNKNOWN


def tri_difference(base: TriValue, subtract: TriValue) -> TriValue:
    # Intersection(base, Not(subtract)) per §5.6.
    return tri_and(base, tri_not(subtract))


# --------------------------------------------------------------------------
# Decision
# --------------------------------------------------------------------------

comptime DECISION_ALLOW = 0
comptime DECISION_DENY = 1
comptime DECISION_INDETERMINATE = 2

comptime REASON_GRANTED = 0
comptime REASON_NO_GRANT = 1
comptime REASON_DENY_GUARD = 2
comptime REASON_DENY_INDETERMINATE = 3
comptime REASON_ALLOW_INDETERMINATE = 4
comptime REASON_UNKNOWN_VIEW = 5
comptime REASON_BUDGET = 6
comptime REASON_NOT_FROZEN = 7


@fieldwise_init
struct Decision(ImplicitlyCopyable, Equatable):
    var kind: UInt8
    var reason: UInt8

    def is_allow(self) -> Bool:
        return self.kind == DECISION_ALLOW

    def __eq__(self, other: Self) -> Bool:
        return self.kind == other.kind and self.reason == other.reason


# --------------------------------------------------------------------------
# Subjects, tuples, attributes
# --------------------------------------------------------------------------

comptime SUBJECT_OBJECT = 0
comptime SUBJECT_USERSET = 1
comptime SUBJECT_PUBLIC = 2


@fieldwise_init
struct SubjectRef(ImplicitlyCopyable, Equatable):
    var kind: UInt8
    var type_name: String
    var id: String
    var relation_id: Int

    @staticmethod
    def user(type_name: String, id: String) -> Self:
        return SubjectRef(SUBJECT_OBJECT, type_name, id, -1)

    @staticmethod
    def userset(type_name: String, id: String, relation_id: Int) -> Self:
        return SubjectRef(SUBJECT_USERSET, type_name, id, relation_id)

    @staticmethod
    def public(type_name: String) -> Self:
        return SubjectRef(SUBJECT_PUBLIC, type_name, "", -1)

    def __eq__(self, other: Self) -> Bool:
        return (
            self.kind == other.kind
            and self.type_name == other.type_name
            and self.id == other.id
            and self.relation_id == other.relation_id
        )


@fieldwise_init
struct RelationTuple(ImplicitlyCopyable, Equatable):
    var tenant: String
    var resource_type: String
    var resource_id: String
    var relation_id: Int
    var subject: SubjectRef

    def __eq__(self, other: Self) -> Bool:
        return (
            self.tenant == other.tenant
            and self.resource_type == other.resource_type
            and self.resource_id == other.resource_id
            and self.relation_id == other.relation_id
            and self.subject == other.subject
        )


@fieldwise_init
struct AttrEntry(ImplicitlyCopyable, Equatable):
    var name: String
    var value: TriValue

    def __eq__(self, other: Self) -> Bool:
        return self.name == other.name and self.value == other.value


def lookup_attr(attrs: List[AttrEntry], name: String) -> TriValue:
    """Missing attribute is Unknown (Indeterminate), never False (§5.4)."""
    for entry in attrs:
        if entry.name == name:
            return entry.value
    return TriValue.UNKNOWN


# --------------------------------------------------------------------------
# Flat rule nodes and views
# --------------------------------------------------------------------------

comptime RULE_DIRECT = 0
comptime RULE_COMPUTED = 1
comptime RULE_UNION = 2
comptime RULE_INTERSECTION = 3
comptime RULE_DIFFERENCE = 4
comptime RULE_NOT = 5
comptime RULE_CONST = 6
comptime RULE_PREDICATE = 7
comptime RULE_TTU = 8


struct RuleNode(Copyable, Movable):
    var kind: UInt8
    var relation_id: Int
    var tupleset_relation: Int
    var computed_view: Int
    var predicate_name: String
    var const_value: Bool
    var children: List[Int]

    def __init__(out self, kind: UInt8):
        self.kind = kind
        self.relation_id = -1
        self.tupleset_relation = -1
        self.computed_view = -1
        self.predicate_name = ""
        self.const_value = False
        self.children = List[Int]()


struct ViewDef(Copyable, Movable):
    var root_node: Int
    var deny_views: List[Int]

    def __init__(out self, root_node: Int):
        self.root_node = root_node
        self.deny_views = List[Int]()


# --------------------------------------------------------------------------
# Filter algebra (flat nodes; design §9.1)
# --------------------------------------------------------------------------

comptime FILTER_CONST = 0
comptime FILTER_TUPLE = 1
comptime FILTER_ATTR = 2
comptime FILTER_AND = 3
comptime FILTER_OR = 4
comptime FILTER_NOT = 5
comptime FILTER_TTU = 6

comptime PLAN_ALWAYS_ALLOW = 0
comptime PLAN_ALWAYS_DENY = 1
comptime PLAN_CONDITIONAL = 2
comptime PLAN_UNSUPPORTED = 3

comptime COMPLETENESS_EXACT = 0
comptime COMPLETENESS_SUPERSET = 1


struct FilterNode(Copyable, Movable):
    var kind: UInt8
    var relation_id: Int
    var tupleset_relation: Int
    var computed_view: Int
    var field_name: String
    var bool_value: Bool
    var children: List[Int]

    def __init__(out self, kind: UInt8):
        self.kind = kind
        self.relation_id = -1
        self.tupleset_relation = -1
        self.computed_view = -1
        self.field_name = ""
        self.bool_value = False
        self.children = List[Int]()


struct FilterPlan(Copyable, Movable):
    var kind: UInt8
    var completeness: UInt8
    var reason: UInt8
    var nodes: List[FilterNode]
    var root: Int

    def __init__(out self, kind: UInt8):
        self.kind = kind
        self.completeness = COMPLETENESS_SUPERSET
        self.reason = 0
        self.nodes = List[FilterNode]()
        self.root = -1


struct _CompileResult(Movable):
    var root: Int
    var representable: Bool
    var exact: Bool

    def __init__(out self, root: Int, representable: Bool, exact: Bool):
        self.root = root
        self.representable = representable
        self.exact = exact


# --------------------------------------------------------------------------
# Runtime facts
# --------------------------------------------------------------------------


@fieldwise_init
struct _Fact(ImplicitlyCopyable, Equatable):
    var view_id: Int
    var resource_type: String
    var resource_id: String
    var subject: SubjectRef

    def __eq__(self, other: Self) -> Bool:
        return (
            self.view_id == other.view_id
            and self.resource_type == other.resource_type
            and self.resource_id == other.resource_id
            and self.subject == other.subject
        )


def _find_fact(facts: List[_Fact], target: _Fact) -> Int:
    for i in range(len(facts)):
        if facts[i] == target:
            return i
    return -1


comptime SW511 = 511
comptime MAX_RULE_DEPTH = 64
comptime MAX_FACTS = 2048


struct AuthzCore(Movable):
    var nodes: List[RuleNode]
    var views: List[ViewDef]
    var tuples: List[RelationTuple]
    var frozen: Bool

    def __init__(out self):
        self.nodes = List[RuleNode]()
        self.views = List[ViewDef]()
        self.tuples = List[RelationTuple]()
        self.frozen = False

    # -- builder -----------------------------------------------------------

    def _push(mut self, var node: RuleNode) -> Int:
        self.nodes.append(node^)
        return len(self.nodes) - 1

    def node_direct(mut self, relation_id: Int) -> Int:
        var node = RuleNode(RULE_DIRECT)
        node.relation_id = relation_id
        return self._push(node^)

    def node_computed(mut self, view_id: Int) -> Int:
        var node = RuleNode(RULE_COMPUTED)
        node.computed_view = view_id
        return self._push(node^)

    def node_predicate(mut self, name: String) -> Int:
        var node = RuleNode(RULE_PREDICATE)
        node.predicate_name = name
        return self._push(node^)

    def node_const(mut self, value: Bool) -> Int:
        var node = RuleNode(RULE_CONST)
        node.const_value = value
        return self._push(node^)

    def node_union(mut self, var children: List[Int]) -> Int:
        var node = RuleNode(RULE_UNION)
        node.children = children^
        return self._push(node^)

    def node_intersection(mut self, var children: List[Int]) -> Int:
        var node = RuleNode(RULE_INTERSECTION)
        node.children = children^
        return self._push(node^)

    def node_difference(mut self, base: Int, subtract: Int) -> Int:
        var node = RuleNode(RULE_DIFFERENCE)
        node.children = [base, subtract]
        return self._push(node^)

    def node_not(mut self, child: Int) -> Int:
        var node = RuleNode(RULE_NOT)
        node.children = [child]
        return self._push(node^)

    def node_ttu(mut self, tupleset_relation: Int, computed_view: Int) -> Int:
        var node = RuleNode(RULE_TTU)
        node.tupleset_relation = tupleset_relation
        node.computed_view = computed_view
        return self._push(node^)

    def new_view(mut self) -> Int:
        """Allocate a view id with a placeholder root (const false), for
        schemas whose views reference each other cyclically."""
        var placeholder = self.node_const(False)
        self.views.append(ViewDef(placeholder))
        return len(self.views) - 1

    def set_root(mut self, view_id: Int, root_node: Int):
        self.views[view_id].root_node = root_node

    def add_view(mut self, root_node: Int) -> Int:
        self.views.append(ViewDef(root_node))
        return len(self.views) - 1

    def add_permission(
        mut self, root_node: Int, var deny_views: List[Int]
    ) -> Int:
        var view = ViewDef(root_node)
        view.deny_views = deny_views^
        self.views.append(view^)
        return len(self.views) - 1

    def add_tuple(
        mut self,
        tenant: String,
        resource_type: String,
        resource_id: String,
        relation_id: Int,
        subject: SubjectRef,
    ):
        self.tuples.append(
            RelationTuple(
                tenant, resource_type, resource_id, relation_id, subject
            )
        )

    # -- freeze --------------------------------------------------------------

    def _depth_ok(self, node_idx: Int, depth: Int) -> Bool:
        if node_idx < 0 or node_idx >= len(self.nodes):
            return False
        if depth > MAX_RULE_DEPTH:
            return False
        var node = self.nodes[node_idx].copy()
        for child in node.children:
            if not self._depth_ok(child, depth + 1):
                return False
        return True

    def _collect_edges(
        self,
        node_idx: Int,
        sign: Int,
        mut targets: List[Int],
        mut signs: List[Int],
    ) -> Bool:
        """Collect (target_view, sign) edges leaving a rule tree; sign
        flips under Not and Difference.subtract. Returns False on a
        malformed reference."""
        if node_idx < 0 or node_idx >= len(self.nodes):
            return False
        var node = self.nodes[node_idx].copy()
        if node.kind == RULE_COMPUTED:
            if node.computed_view < 0 or node.computed_view >= len(self.views):
                return False
            targets.append(node.computed_view)
            signs.append(sign)
            return True
        if node.kind == RULE_TTU:
            if (
                node.tupleset_relation < 0
                or node.tupleset_relation >= len(self.views)
                or node.computed_view < 0
                or node.computed_view >= len(self.views)
            ):
                return False
            targets.append(node.computed_view)
            signs.append(sign)
            return True
        if node.kind == RULE_NOT:
            if len(node.children) != 1:
                return False
            return self._collect_edges(node.children[0], -sign, targets, signs)
        if node.kind == RULE_DIFFERENCE:
            if len(node.children) != 2:
                return False
            if not self._collect_edges(
                node.children[0], sign, targets, signs
            ):
                return False
            return self._collect_edges(
                node.children[1], -sign, targets, signs
            )
        # Union / Intersection / leaves: polarity unchanged.
        for child in node.children:
            if not self._collect_edges(child, sign, targets, signs):
                return False
        return True

    def freeze(mut self) -> Int:
        """Validate and seal the schema. Returns 0 on success, SW511 on
        any schema/stratification failure (unknown refs, malformed trees,
        negative cycles)."""
        var adj = List[List[Int]]()
        var neg_edges = List[List[Int]]()
        for _vi in range(len(self.views)):
            adj.append(List[Int]())
            neg_edges.append(List[Int]())
        for vi in range(len(self.views)):
            var view = self.views[vi].copy()
            if view.root_node < 0 or view.root_node >= len(self.nodes):
                return SW511
            if not self._depth_ok(view.root_node, 0):
                return SW511
            for dv in view.deny_views:
                if dv < 0 or dv >= len(self.views):
                    return SW511
            var targets = List[Int]()
            var signs = List[Int]()
            if not self._collect_edges(view.root_node, 1, targets, signs):
                return SW511
            # Deny guards evaluate their views under negation at the
            # permission level, but that negation is *outside* the guard
            # view's own graph (it cannot create a cycle back), so guard
            # references are plain existence checks above. Edges *within*
            # a view are what stratification constrains.
            for ei in range(len(targets)):
                adj[vi].append(targets[ei])
                if signs[ei] < 0:
                    neg_edges[vi].append(targets[ei])
        # Negative cycle: a negative edge u->v with v reaching u.
        for u in range(len(self.views)):
            for v in neg_edges[u]:
                if self._reaches(adj, v, u):
                    return SW511
        self.frozen = True
        return 0

    def _reaches(self, adj: List[List[Int]], start: Int, goal: Int) -> Bool:
        var seen = List[Bool]()
        for _ in range(len(adj)):
            seen.append(False)
        var stack = List[Int]()
        stack.append(start)
        seen[start] = True
        while len(stack) > 0:
            var cur = stack[len(stack) - 1]
            _ = stack.pop()
            if cur == goal:
                return True
            for nxt in adj[cur]:
                if not seen[nxt]:
                    seen[nxt] = True
                    stack.append(nxt)
        return False

    # -- fact graph ------------------------------------------------------------

    def _matching(
        self,
        tenant: String,
        resource_type: String,
        resource_id: String,
        relation_id: Int,
    ) -> List[RelationTuple]:
        var out = List[RelationTuple]()
        for tup in self.tuples:
            if (
                tup.tenant == tenant
                and tup.resource_type == resource_type
                and tup.resource_id == resource_id
                and tup.relation_id == relation_id
            ):
                out.append(tup)
        return out^

    def _collect_deps(
        self,
        node_idx: Int,
        fact: _Fact,
        tenant: String,
        sign: Int,
        mut facts: List[_Fact],
        mut deps: List[List[Int]],
        mut signs: List[List[Int]],
        cur: Int,
    ) -> Bool:
        """Append dep facts reachable from ``fact``'s rule subtree.
        Returns False when the MAX_FACTS budget is exceeded."""
        var node = self.nodes[node_idx].copy()
        if node.kind == RULE_DIRECT:
            var rel = node.relation_id
            var matched = self._matching(
                tenant, fact.resource_type, fact.resource_id, rel
            )
            for tup in matched:
                if tup.subject.kind == SUBJECT_USERSET:
                    if (
                        tup.subject.relation_id < 0
                        or tup.subject.relation_id >= len(self.views)
                    ):
                        continue
                    var dep = _Fact(
                        tup.subject.relation_id,
                        tup.subject.type_name,
                        tup.subject.id,
                        fact.subject,
                    )
                    if not self._add_dep(
                        dep, sign, facts, deps, signs, cur
                    ):
                        return False
            return True
        if node.kind == RULE_COMPUTED:
            var dep = _Fact(
                node.computed_view,
                fact.resource_type,
                fact.resource_id,
                fact.subject,
            )
            return self._add_dep(dep, sign, facts, deps, signs, cur)
        if node.kind == RULE_TTU:
            var matched = self._matching(
                tenant,
                fact.resource_type,
                fact.resource_id,
                node.tupleset_relation,
            )
            for tup in matched:
                if tup.subject.kind == SUBJECT_PUBLIC:
                    continue
                var dep = _Fact(
                    node.computed_view,
                    tup.subject.type_name,
                    tup.subject.id,
                    fact.subject,
                )
                if not self._add_dep(dep, sign, facts, deps, signs, cur):
                    return False
            return True
        if node.kind == RULE_NOT:
            if len(node.children) != 1:
                return True
            return self._collect_deps(
                node.children[0], fact, tenant, -sign, facts, deps, signs, cur
            )
        if node.kind == RULE_DIFFERENCE:
            if len(node.children) != 2:
                return True
            if not self._collect_deps(
                node.children[0], fact, tenant, sign, facts, deps, signs, cur
            ):
                return False
            return self._collect_deps(
                node.children[1], fact, tenant, -sign, facts, deps, signs, cur
            )
        for child in node.children:
            if not self._collect_deps(
                child, fact, tenant, sign, facts, deps, signs, cur
            ):
                return False
        return True

    def _add_dep(
        self,
        dep: _Fact,
        sign: Int,
        mut facts: List[_Fact],
        mut deps: List[List[Int]],
        mut signs: List[List[Int]],
        cur: Int,
    ) -> Bool:
        var idx = _find_fact(facts, dep)
        if idx < 0:
            if len(facts) >= MAX_FACTS:
                return False
            facts.append(dep)
            deps.append(List[Int]())
            signs.append(List[Int]())
            idx = len(facts) - 1
        deps[cur].append(idx)
        signs[cur].append(sign)
        return True

    def _eval_node(
        self,
        node_idx: Int,
        fact: _Fact,
        facts: List[_Fact],
        values: List[TriValue],
        tenant: String,
        root_type: String,
        root_id: String,
        attrs: List[AttrEntry],
    ) -> TriValue:
        var node = self.nodes[node_idx].copy()
        if node.kind == RULE_DIRECT:
            var rel = node.relation_id
            var matched = self._matching(
                tenant, fact.resource_type, fact.resource_id, rel
            )
            var saw_unknown = False
            for tup in matched:
                if tup.subject.kind == SUBJECT_PUBLIC:
                    return TriValue.TRUE
                if tup.subject.kind == SUBJECT_OBJECT:
                    if tup.subject == fact.subject:
                        return TriValue.TRUE
                else:  # userset: membership is a dep fact
                    var dep = _Fact(
                        tup.subject.relation_id,
                        tup.subject.type_name,
                        tup.subject.id,
                        fact.subject,
                    )
                    var di = _find_fact(facts, dep)
                    if di >= 0:
                        var dv = values[di]
                        if dv.is_true():
                            return TriValue.TRUE
                        if not dv.is_false():
                            saw_unknown = True
            return TriValue.UNKNOWN if saw_unknown else TriValue.FALSE
        if node.kind == RULE_COMPUTED:
            var dep = _Fact(
                node.computed_view,
                fact.resource_type,
                fact.resource_id,
                fact.subject,
            )
            var di = _find_fact(facts, dep)
            if di < 0:
                return TriValue.FALSE
            return values[di]
        if node.kind == RULE_PREDICATE:
            if fact.resource_type == root_type and fact.resource_id == root_id:
                return lookup_attr(attrs, node.predicate_name)
            return TriValue.UNKNOWN
        if node.kind == RULE_CONST:
            return TriValue.TRUE if node.const_value else TriValue.FALSE
        if node.kind == RULE_NOT:
            if len(node.children) != 1:
                return TriValue.UNKNOWN
            return tri_not(
                self._eval_node(
                    node.children[0],
                    fact,
                    facts,
                    values,
                    tenant,
                    root_type,
                    root_id,
                    attrs,
                )
            )
        if node.kind == RULE_DIFFERENCE:
            if len(node.children) != 2:
                return TriValue.UNKNOWN
            var base = self._eval_node(
                node.children[0],
                fact,
                facts,
                values,
                tenant,
                root_type,
                root_id,
                attrs,
            )
            var sub = self._eval_node(
                node.children[1],
                fact,
                facts,
                values,
                tenant,
                root_type,
                root_id,
                attrs,
            )
            return tri_difference(base, sub)
        if node.kind == RULE_TTU:
            var matched = self._matching(
                tenant,
                fact.resource_type,
                fact.resource_id,
                node.tupleset_relation,
            )
            var saw_unknown = False
            for tup in matched:
                if tup.subject.kind == SUBJECT_PUBLIC:
                    continue
                var dep = _Fact(
                    node.computed_view,
                    tup.subject.type_name,
                    tup.subject.id,
                    fact.subject,
                )
                var di = _find_fact(facts, dep)
                if di >= 0:
                    var dv = values[di]
                    if dv.is_true():
                        return TriValue.TRUE
                    if not dv.is_false():
                        saw_unknown = True
            return TriValue.UNKNOWN if saw_unknown else TriValue.FALSE
        if node.kind == RULE_UNION:
            var acc = TriValue.FALSE
            for child in node.children:
                acc = tri_or(
                    acc,
                    self._eval_node(
                        child,
                        fact,
                        facts,
                        values,
                        tenant,
                        root_type,
                        root_id,
                        attrs,
                    ),
                )
                if acc.is_true():
                    return acc
            return acc
        if node.kind == RULE_INTERSECTION:
            var acc = TriValue.TRUE
            for child in node.children:
                acc = tri_and(
                    acc,
                    self._eval_node(
                        child,
                        fact,
                        facts,
                        values,
                        tenant,
                        root_type,
                        root_id,
                        attrs,
                    ),
                )
                if acc.is_false():
                    return acc
            return acc
        return TriValue.UNKNOWN

    def _solve_fact(
        self,
        root: _Fact,
        tenant: String,
        attrs: List[AttrEntry],
    ) -> TriValue:
        """Least-fixed-point evaluation of one fact (design §7.2)."""
        var facts = List[_Fact]()
        var deps = List[List[Int]]()
        var signs = List[List[Int]]()
        facts.append(root)
        deps.append(List[Int]())
        signs.append(List[Int]())
        var expanded_upto = 0
        while expanded_upto < len(facts):
            var cur = expanded_upto
            expanded_upto += 1
            var fact = facts[cur]
            if fact.view_id < 0 or fact.view_id >= len(self.views):
                return TriValue.UNKNOWN  # unvalidated tuple ref: fail closed
            var root_node = self.views[fact.view_id].root_node
            if not self._collect_deps(
                root_node, fact, tenant, 1, facts, deps, signs, cur
            ):
                return TriValue.UNKNOWN  # fact budget exhausted: fail closed
        var n = len(facts)

        # Reachability + SCCs (mutual reachability; n is budget-bounded).
        var reach = List[List[Bool]]()
        for i in range(n):
            var row = List[Bool]()
            for _ in range(n):
                row.append(False)
            reach.append(row^)
            var stack = List[Int]()
            stack.append(i)
            reach[i][i] = True
            while len(stack) > 0:
                var cur2 = stack[len(stack) - 1]
                _ = stack.pop()
                for nxt in deps[cur2]:
                    if not reach[i][nxt]:
                        reach[i][nxt] = True
                        stack.append(nxt)
        var scc_of = List[Int]()
        for _ in range(n):
            scc_of.append(-1)
        var sccs = List[List[Int]]()
        for i in range(n):
            if scc_of[i] >= 0:
                continue
            var members = List[Int]()
            for j in range(n):
                if reach[i][j] and reach[j][i]:
                    members.append(j)
                    scc_of[j] = len(sccs)
            sccs.append(members^)
        var n_scc = len(sccs)

        # Poison SCCs containing an intra-SCC negative edge (cannot arise
        # from a frozen stratified schema; fail closed if it ever does).
        var poisoned = List[Bool]()
        for _ in range(n_scc):
            poisoned.append(False)
        for i in range(n):
            for ei in range(len(deps[i])):
                var j = deps[i][ei]
                if signs[i][ei] < 0 and scc_of[j] == scc_of[i]:
                    poisoned[scc_of[i]] = True

        # Kahn topological order over the condensation, deps first.
        var order = List[Int]()
        var done = List[Bool]()
        for _ in range(n_scc):
            done.append(False)
        for _step in range(n_scc):
            for s in range(n_scc):
                if done[s]:
                    continue
                var ready = True
                for member in sccs[s]:
                    for dep_idx in deps[member]:
                        var ds = scc_of[dep_idx]
                        if ds != s and not done[ds]:
                            ready = False
                if ready:
                    done[s] = True
                    order.append(s)
                    break

        var values = List[TriValue]()
        for _ in range(n):
            values.append(TriValue.FALSE)
        for s in order:
            if poisoned[s]:
                for member in sccs[s]:
                    values[member] = TriValue.UNKNOWN
                continue
            var max_passes = 2 * len(sccs[s]) + 2
            var converged = False
            for _pass in range(max_passes):
                var changed = False
                for member in sccs[s]:
                    var fact = facts[member]
                    var root_node = self.views[fact.view_id].root_node
                    var new_val = self._eval_node(
                        root_node,
                        fact,
                        facts,
                        values,
                        tenant,
                        root.resource_type,
                        root.resource_id,
                        attrs,
                    )
                    if new_val != values[member]:
                        values[member] = new_val
                        changed = True
                if not changed:
                    converged = True
                    break
            if not converged:
                for member in sccs[s]:
                    values[member] = TriValue.UNKNOWN
        return values[0]

    # -- check ---------------------------------------------------------------

    def check(
        self,
        tenant: String,
        subject: SubjectRef,
        action_view: Int,
        resource_type: String,
        resource_id: String,
        attrs: List[AttrEntry],
    ) -> Decision:
        """Total three-valued check with deny-overrides (§5.6/§7.1)."""
        if not self.frozen:
            return Decision(DECISION_INDETERMINATE, REASON_NOT_FROZEN)
        if action_view < 0 or action_view >= len(self.views):
            return Decision(DECISION_INDETERMINATE, REASON_UNKNOWN_VIEW)
        var root = _Fact(action_view, resource_type, resource_id, subject)
        var allow_val = self._solve_fact(root, tenant, attrs)
        # Deny guards first: True denies, Unknown denies (fail closed).
        var deny_unknown = False
        for dv in self.views[action_view].deny_views:
            var droot = _Fact(dv, resource_type, resource_id, subject)
            var dval = self._solve_fact(droot, tenant, attrs)
            if dval.is_true():
                return Decision(DECISION_DENY, REASON_DENY_GUARD)
            if not dval.is_false():
                deny_unknown = True
        if deny_unknown:
            return Decision(DECISION_DENY, REASON_DENY_INDETERMINATE)
        if allow_val.is_true():
            return Decision(DECISION_ALLOW, REASON_GRANTED)
        if not allow_val.is_false():
            return Decision(DECISION_INDETERMINATE, REASON_ALLOW_INDETERMINATE)
        return Decision(DECISION_DENY, REASON_NO_GRANT)

    # -- filter compilation ----------------------------------------------------

    def _expr_has_attr(self, nodes: List[FilterNode], root: Int) -> Bool:
        if root < 0 or root >= len(nodes):
            return False
        var node = nodes[root].copy()
        if node.kind == FILTER_ATTR:
            return True
        for child in node.children:
            if self._expr_has_attr(nodes, child):
                return True
        return False

    def _compile_node(
        self,
        mut out_nodes: List[FilterNode],
        node_idx: Int,
        visiting: List[Int],
    ) -> _CompileResult:
        var node = self.nodes[node_idx].copy()
        if node.kind == RULE_DIRECT:
            var fnode = FilterNode(FILTER_TUPLE)
            fnode.relation_id = node.relation_id
            out_nodes.append(fnode^)
            return _CompileResult(len(out_nodes) - 1, True, True)
        if node.kind == RULE_PREDICATE:
            var fnode = FilterNode(FILTER_ATTR)
            fnode.field_name = node.predicate_name
            out_nodes.append(fnode^)
            return _CompileResult(len(out_nodes) - 1, True, True)
        if node.kind == RULE_CONST:
            var fnode = FilterNode(FILTER_CONST)
            fnode.bool_value = node.const_value
            out_nodes.append(fnode^)
            return _CompileResult(len(out_nodes) - 1, True, True)
        if node.kind == RULE_COMPUTED:
            var target = node.computed_view
            if target < 0 or target >= len(self.views):
                return _CompileResult(-1, False, False)
            if target in visiting:
                return _CompileResult(-1, False, False)
            var next_visiting = visiting.copy()
            next_visiting.append(target)
            return self._compile_node(
                out_nodes, self.views[target].root_node, next_visiting
            )
        if node.kind == RULE_TTU:
            # Leaf evaluated by tuple expansion; always labelled Superset
            # because general SQL lowering of TTU is not proven in this
            # core (design §9.4 bound). Cyclic computed views are
            # unrepresentable here and widen at the enclosing polarity.
            if node.computed_view in visiting:
                return _CompileResult(-1, False, False)
            var fnode = FilterNode(FILTER_TTU)
            fnode.tupleset_relation = node.tupleset_relation
            fnode.computed_view = node.computed_view
            out_nodes.append(fnode^)
            return _CompileResult(len(out_nodes) - 1, True, False)
        if node.kind == RULE_NOT:
            if len(node.children) != 1:
                return _CompileResult(-1, False, False)
            var child = self._compile_node(
                out_nodes, node.children[0], visiting
            )
            if not child.representable:
                return _CompileResult(-1, False, False)
            var fnode = FilterNode(FILTER_NOT)
            fnode.children = [child.root]
            out_nodes.append(fnode^)
            # Nullable (attr) leaves under negation: SQL NULL semantics
            # are not proven Kleene-equivalent here -> Superset (§9.4).
            var exact = child.exact and not self._expr_has_attr(
                out_nodes, child.root
            )
            return _CompileResult(len(out_nodes) - 1, True, exact)
        if node.kind == RULE_DIFFERENCE:
            if len(node.children) != 2:
                return _CompileResult(-1, False, False)
            var base = self._compile_node(
                out_nodes, node.children[0], visiting
            )
            if not base.representable:
                return _CompileResult(-1, False, False)
            var sub = self._compile_node(
                out_nodes, node.children[1], visiting
            )
            if not sub.representable:
                # Dropping an unrepresentable subtract widens soundly.
                return _CompileResult(base.root, True, False)
            var not_node = FilterNode(FILTER_NOT)
            not_node.children = [sub.root]
            out_nodes.append(not_node^)
            var not_idx = len(out_nodes) - 1
            var and_node = FilterNode(FILTER_AND)
            and_node.children = [base.root, not_idx]
            out_nodes.append(and_node^)
            var exact = (
                base.exact
                and sub.exact
                and not self._expr_has_attr(out_nodes, sub.root)
            )
            return _CompileResult(len(out_nodes) - 1, True, exact)
        if node.kind == RULE_UNION or node.kind == RULE_INTERSECTION:
            var child_roots = List[Int]()
            var exact = True
            for child in node.children:
                var res = self._compile_node(out_nodes, child, visiting)
                if not res.representable:
                    return _CompileResult(-1, False, False)
                child_roots.append(res.root)
                if not res.exact:
                    exact = False
            var fkind = FILTER_OR if node.kind == RULE_UNION else FILTER_AND
            var fnode = FilterNode(UInt8(fkind))
            fnode.children = child_roots^
            out_nodes.append(fnode^)
            return _CompileResult(len(out_nodes) - 1, True, exact)
        return _CompileResult(-1, False, False)

    def filter(
        self,
        tenant: String,
        subject: SubjectRef,
        action_view: Int,
        resource_type: String,
    ) -> FilterPlan:
        """Compile a sound filter plan (§9.2/§9.3). Never widens to
        AlwaysAllow; widening yields Conditional(Const(true), Superset)
        or Unsupported, both of which still require post-check/refusal."""
        if not self.frozen:
            var bad = FilterPlan(PLAN_UNSUPPORTED)
            bad.reason = REASON_NOT_FROZEN
            return bad^
        if action_view < 0 or action_view >= len(self.views):
            var bad2 = FilterPlan(PLAN_UNSUPPORTED)
            bad2.reason = REASON_UNKNOWN_VIEW
            return bad2^
        var nodes = List[FilterNode]()
        var visiting = List[Int]()
        visiting.append(action_view)
        var allow_res = self._compile_node(
            nodes, self.views[action_view].root_node, visiting
        )
        if not allow_res.representable:
            var widened = FilterPlan(PLAN_CONDITIONAL)
            widened.completeness = COMPLETENESS_SUPERSET
            var cnode = FilterNode(FILTER_CONST)
            cnode.bool_value = True
            nodes.append(cnode^)
            widened.nodes = nodes^
            widened.root = len(widened.nodes) - 1
            return widened^

        var exact = allow_res.exact
        var conjuncts = List[Int]()
        conjuncts.append(allow_res.root)
        for dv in self.views[action_view].deny_views:
            var dvisiting = List[Int]()
            dvisiting.append(dv)
            var dres = self._compile_node(
                nodes, self.views[dv].root_node, dvisiting
            )
            if not dres.representable:
                # Dropping an unrepresentable deny guard widens soundly.
                exact = False
                continue
            if nodes[dres.root].kind == FILTER_CONST and not nodes[
                dres.root
            ].bool_value:
                continue  # deny is provably False: conjunct is True
            if self._expr_has_attr(nodes, dres.root):
                exact = False
            var not_node = FilterNode(FILTER_NOT)
            not_node.children = [dres.root]
            nodes.append(not_node^)
            conjuncts.append(len(nodes) - 1)

        var plan = FilterPlan(PLAN_CONDITIONAL)
        if len(conjuncts) == 1:
            plan.root = conjuncts[0]
        else:
            var and_node = FilterNode(FILTER_AND)
            and_node.children = conjuncts^
            nodes.append(and_node^)
            plan.root = len(nodes) - 1
        plan.nodes = nodes^

        # Collapse only provably-unconditional exact plans (§9.3).
        var root_node = plan.nodes[plan.root].copy()
        if root_node.kind == FILTER_CONST:
            if root_node.bool_value and exact:
                var aa = FilterPlan(PLAN_ALWAYS_ALLOW)
                aa.completeness = COMPLETENESS_EXACT
                aa.nodes = List[FilterNode]()
                aa.root = -1
                return aa^
            if not root_node.bool_value and exact:
                var ad = FilterPlan(PLAN_ALWAYS_DENY)
                ad.completeness = COMPLETENESS_EXACT
                ad.nodes = List[FilterNode]()
                ad.root = -1
                return ad^
        plan.completeness = (
            COMPLETENESS_EXACT if exact else COMPLETENESS_SUPERSET
        )
        return plan^

    # -- filter evaluation (in-core admits; SQL lowering is downstream) --------

    def _eval_direct_leaf(
        self,
        tenant: String,
        subject: SubjectRef,
        resource_type: String,
        resource_id: String,
        relation_id: Int,
        attrs: List[AttrEntry],
    ) -> Bool:
        var fact = _Fact(relation_id, resource_type, resource_id, subject)
        if relation_id < 0 or relation_id >= len(self.views):
            var matched = self._matching(
                tenant, resource_type, resource_id, relation_id
            )
            for tup in matched:
                if tup.subject.kind == SUBJECT_PUBLIC:
                    return True
                if (
                    tup.subject.kind == SUBJECT_OBJECT
                    and tup.subject == subject
                ):
                    return True
            return False
        return self._solve_fact(fact, tenant, attrs).is_true()

    def _eval_ttu_leaf(
        self,
        tenant: String,
        subject: SubjectRef,
        resource_type: String,
        resource_id: String,
        tupleset_relation: Int,
        computed_view: Int,
        attrs: List[AttrEntry],
    ) -> Bool:
        var matched = self._matching(
            tenant, resource_type, resource_id, tupleset_relation
        )
        for tup in matched:
            if tup.subject.kind == SUBJECT_PUBLIC:
                continue
            var dep = _Fact(
                computed_view,
                tup.subject.type_name,
                tup.subject.id,
                subject,
            )
            if dep.view_id < 0 or dep.view_id >= len(self.views):
                continue
            if self._solve_fact(dep, tenant, attrs).is_true():
                return True
        return False

    def _eval_filter_node(
        self,
        plan: FilterPlan,
        node_idx: Int,
        tenant: String,
        subject: SubjectRef,
        resource_type: String,
        resource_id: String,
        attrs: List[AttrEntry],
    ) -> Bool:
        var node = plan.nodes[node_idx].copy()
        if node.kind == FILTER_CONST:
            return node.bool_value
        if node.kind == FILTER_ATTR:
            # SQL-style: only a definite TRUE admits; Unknown/NULL does not.
            return lookup_attr(attrs, node.field_name).is_true()
        if node.kind == FILTER_TUPLE:
            return self._eval_direct_leaf(
                tenant,
                subject,
                resource_type,
                resource_id,
                node.relation_id,
                attrs,
            )
        if node.kind == FILTER_TTU:
            return self._eval_ttu_leaf(
                tenant,
                subject,
                resource_type,
                resource_id,
                node.tupleset_relation,
                node.computed_view,
                attrs,
            )
        if node.kind == FILTER_NOT:
            if len(node.children) != 1:
                return False
            return not self._eval_filter_node(
                plan,
                node.children[0],
                tenant,
                subject,
                resource_type,
                resource_id,
                attrs,
            )
        if node.kind == FILTER_AND:
            for child in node.children:
                if not self._eval_filter_node(
                    plan, child, tenant, subject, resource_type, resource_id,
                    attrs,
                ):
                    return False
            return True
        if node.kind == FILTER_OR:
            for child in node.children:
                if self._eval_filter_node(
                    plan, child, tenant, subject, resource_type, resource_id,
                    attrs,
                ):
                    return True
            return False
        return False

    def filter_admits(
        self,
        plan: FilterPlan,
        tenant: String,
        subject: SubjectRef,
        resource_type: String,
        resource_id: String,
        attrs: List[AttrEntry],
    ) -> Bool:
        """Whether a row passes ``plan``. Unsupported plans admit nothing
        (fail closed; they must never release rows unfiltered)."""
        if plan.kind == PLAN_ALWAYS_ALLOW:
            return True
        if plan.kind == PLAN_ALWAYS_DENY or plan.kind == PLAN_UNSUPPORTED:
            return False
        if plan.root < 0:
            return False
        return self._eval_filter_node(
            plan, plan.root, tenant, subject, resource_type, resource_id, attrs
        )
