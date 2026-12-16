"""Non-vacuous security counterexamples for the sweet-auth core.

Every test pins a concrete attack/failure mode from the spec: bit-flip
timing comparisons, secret leakage through formatting, skew-floor eviction
anti-resurrection/anti-lockout, evaluation-order dependence on positive
cycles (REVIEW-FINDINGS s4.4 shape), unstratified negation (SW511),
indeterminate-deny fail-closed semantics, cross-tenant tuple leakage, and
filter-plan soundness over all 3^5 Kleene assignments.
"""

from std.testing import assert_equal, assert_false, assert_true
from sweet.auth.crypto import (
    SecretBytes,
    ct_eq,
    ct_eq_str,
    ct_select,
    volatile_zero_span,
)
from sweet.auth.revocation import NO_FLOOR, RevocationFilter
from sweet.auth.authz import (
    AuthzCore,
    AttrEntry,
    Decision,
    SubjectRef,
    TriValue,
    tri_and,
    tri_difference,
    tri_not,
    tri_or,
    DECISION_ALLOW,
    DECISION_DENY,
    DECISION_INDETERMINATE,
    PLAN_ALWAYS_ALLOW,
    PLAN_ALWAYS_DENY,
    PLAN_CONDITIONAL,
    COMPLETENESS_EXACT,
    COMPLETENESS_SUPERSET,
    FILTER_CONST,
    REASON_DENY_GUARD,
    REASON_DENY_INDETERMINATE,
    REASON_NO_GRANT,
    REASON_NOT_FROZEN,
    SW511,
)


# --------------------------------------------------------------------------
# crypto: ct_eq + SecretBytes
# --------------------------------------------------------------------------


def test_ct_eq() raises:
    var base: List[UInt8] = [0x10, 0x22, 0x33, 0x44, 0x55, 0x66, 0x77, 0x18]
    var same: List[UInt8] = [0x10, 0x22, 0x33, 0x44, 0x55, 0x66, 0x77, 0x18]
    var first_flip: List[UInt8] = [
        0x11, 0x22, 0x33, 0x44, 0x55, 0x66, 0x77, 0x18
    ]
    var last_flip: List[UInt8] = [
        0x10, 0x22, 0x33, 0x44, 0x55, 0x66, 0x77, 0x19
    ]
    var shorter: List[UInt8] = [0x10, 0x22, 0x33, 0x44, 0x55, 0x66, 0x77]
    var longer: List[UInt8] = [
        0x10, 0x22, 0x33, 0x44, 0x55, 0x66, 0x77, 0x18, 0x19
    ]
    var empty: List[UInt8] = []
    var empty2: List[UInt8] = []
    assert_true(ct_eq(base, same))
    assert_false(ct_eq(base, first_flip))
    assert_false(ct_eq(base, last_flip))
    assert_false(ct_eq(base, shorter))
    assert_false(ct_eq(shorter, base))
    assert_false(ct_eq(base, longer))
    assert_false(ct_eq(longer, base))
    assert_true(ct_eq(empty, empty2))
    assert_false(ct_eq(empty, base))
    assert_false(ct_eq(base, empty))
    var with_zero: List[UInt8] = [0x10, 0x00, 0x33]
    var without_zero: List[UInt8] = [0x10, 0x33]
    assert_false(ct_eq(with_zero, without_zero))
    assert_true(ct_eq_str("canary-7f3a", "canary-7f3a"))
    assert_false(ct_eq_str("canary-7f3a", "canary-7f3b"))
    assert_false(ct_eq_str("canary-7f3a", "canary-7f3a00"))
    assert_false(ct_eq_str("", "x"))
    assert_equal(Int(ct_select(UInt8(0xFF), UInt8(7), UInt8(9))), 7)
    assert_equal(Int(ct_select(UInt8(0x00), UInt8(7), UInt8(9))), 9)
    assert_equal(Int(ct_select(UInt8(0xFF), UInt8(0), UInt8(255))), 0)
    assert_equal(Int(ct_select(UInt8(0x00), UInt8(0), UInt8(255))), 255)


def _moved_len(text: String) -> Int:
    var s = SecretBytes(text)
    var moved = s^
    return len(moved)


def test_secret_bytes() raises:
    var canary = "sk-live-CANARY-9f27"
    var secret = SecretBytes(canary)
    assert_equal(len(secret), 19)
    assert_equal(Int(secret.byte_at(0)), 115)  # 's'
    assert_equal(Int(secret.byte_at(18)), 55)  # '7'
    assert_false(secret.is_zeroized())
    # Formatting must never leak canary bytes (exact equality proves it).
    assert_equal(String(secret), "[REDACTED]")
    assert_equal(secret.redacted(), "[REDACTED]")
    # Move transfers the handle (consuming the source).
    assert_equal(_moved_len(canary), 19)
    var moved = SecretBytes(canary)
    assert_equal(len(moved), 19)
    assert_equal(Int(moved.byte_at(0)), 115)
    # Explicit zeroize wipes every backing byte; idempotent.
    moved.zeroize()
    assert_true(moved.is_zeroized())
    for i in range(len(moved)):
        assert_equal(Int(moved.byte_at(i)), 0)
    moved.zeroize()
    assert_true(moved.is_zeroized())
    assert_equal(len(moved), 19)
    assert_equal(String(moved), "[REDACTED]")
    # List-constructed secret zeroizes the same way.
    var secret_bytes_list: List[UInt8] = [65, 66, 67]
    var from_list = SecretBytes(secret_bytes_list^)
    assert_equal(Int(from_list.byte_at(1)), 66)
    from_list.zeroize()
    assert_true(from_list.is_zeroized())
    # Empty secret: vacuously zeroized, still redacted.
    var empty_secret = SecretBytes("")
    assert_equal(len(empty_secret), 0)
    assert_true(empty_secret.is_zeroized())
    assert_equal(String(empty_secret), "[REDACTED]")
    empty_secret.zeroize()
    assert_true(empty_secret.is_zeroized())
    # volatile_zero_span wipes a caller buffer in place.
    var buf: List[UInt8] = [65, 66, 67, 68]
    var buf_span = Span[UInt8, MutAnyOrigin](
        unsafe_ptr=buf.unsafe_ptr().unsafe_origin_cast[MutAnyOrigin](),
        length=len(buf),
    )
    volatile_zero_span(buf_span)
    for i in range(len(buf)):
        assert_equal(Int(buf[i]), 0)


# --------------------------------------------------------------------------
# revocation: skew-dominated floor eviction (AUTH-09)
# --------------------------------------------------------------------------


def _saturated_tenant_a() -> RevocationFilter:
    var f = RevocationFilter(Int64(5))  # max_clock_skew_s = 5
    f.revoke_subject("tenantA", "userA", 0, 100, 500, 900, 100)
    f.revoke_subject("tenantA", "userB", 0, 103, 1, 900, 100)
    f.revoke_subject("tenantA", "userC", 0, 110, 1, 900, 100)
    f.revoke_subject("tenantA", "userD", 0, 120, 1, 900, 100)
    return f^


def test_revocation_skew_eviction() raises:
    var f = _saturated_tenant_a()
    # Before eviction: strict subject watermark semantics.
    assert_equal(f.tenant_floor("tenantA"), NO_FLOOR)
    assert_true(f.is_accepted("tenantA", "userA", 0, 101, 500))
    assert_false(f.is_accepted("tenantA", "userA", 0, 100, 500))
    assert_false(f.is_accepted("tenantA", "userA", 0, 200, 499))
    assert_false(f.is_accepted("tenantA", "userA", 0, 101, 4))

    # 5th subject saturates the bucket: victim = argmin = userA (100).
    # Floor promotes to max(100, now+skew=105) = 105. auth_ver 500 NEVER
    # promoted (no such floor field exists).
    f.revoke_subject("tenantA", "userE", 0, 100, 1, 900, 100)
    assert_equal(f.tenant_floor("tenantA"), Int64(105))
    assert_false(f.subject_watermark("tenantA", "userA", 0).__bool__())
    assert_true(f.subject_watermark("tenantA", "userB", 0).__bool__())
    assert_true(f.subject_watermark("tenantA", "userC", 0).__bool__())
    assert_true(f.subject_watermark("tenantA", "userE", 0).__bool__())

    # Anti-resurrection: stale +skew token and exact-boundary token.
    assert_false(f.is_accepted("tenantA", "userA", 0, 101, 4))
    assert_false(f.is_accepted("tenantA", "userA", 0, 105, 500))
    assert_false(f.is_accepted("tenantA", "userA", 0, 105, 4))

    # Anti-lockout: innocent userB (auth_ver=1) refreshes after floor.
    assert_true(f.is_accepted("tenantA", "userB", 0, 106, 1))
    assert_false(f.is_accepted("tenantA", "userB", 0, 105, 1))
    assert_false(f.is_accepted("tenantA", "userB", 0, 103, 1))
    # Even a brand-new subject with auth_ver=0 is not locked out by A's 500.
    assert_true(f.is_accepted("tenantA", "userNew", 0, 106, 0))
    # User A themselves can also refresh cleanly after the floor: their
    # watermark is gone, the timestamp floor is the only gate.
    assert_true(f.is_accepted("tenantA", "userA", 0, 106, 500))

    # Tenant B completely unaffected by tenant A's eviction.
    assert_equal(f.tenant_floor("tenantB"), NO_FLOOR)
    assert_true(f.is_accepted("tenantB", "userA", 0, 101, 4))
    assert_true(f.is_accepted("tenantB", "userB", 0, 50, 0))


def test_revocation_expired_reclaim_and_monotonic() raises:
    var f = RevocationFilter(Int64(5))
    # Four already-expired watermarks (expire at 50, now=100): reclaim is
    # lossless and must NOT promote any floor.
    f.revoke_subject("tenantC", "u1", 0, 10, 1, 50, 100)
    f.revoke_subject("tenantC", "u2", 0, 20, 1, 50, 100)
    f.revoke_subject("tenantC", "u3", 0, 30, 1, 50, 100)
    f.revoke_subject("tenantC", "u4", 0, 40, 1, 50, 100)
    f.revoke_subject("tenantC", "u5", 0, 45, 1, 900, 100)
    assert_equal(f.tenant_floor("tenantC"), NO_FLOOR)
    assert_true(f.subject_watermark("tenantC", "u5", 0).__bool__())
    assert_true(f.is_accepted("tenantC", "u5", 0, 46, 1))

    # Re-revocation only strengthens (monotonic): weaker second call is a
    # no-op on thresholds.
    f.revoke_subject("tenantD", "u1", 0, 100, 5, 900, 100)
    f.revoke_subject("tenantD", "u1", 0, 50, 1, 900, 100)
    var w = f.subject_watermark("tenantD", "u1", 0).value()
    assert_equal(w.min_issued_at_s, Int64(100))
    assert_equal(w.min_auth_ver, UInt32(5))
    assert_false(f.is_accepted("tenantD", "u1", 0, 51, 5))
    assert_true(f.is_accepted("tenantD", "u1", 0, 101, 5))

    # Global floor: strict >, monotonic.
    f.revoke_global(Int64(50))
    assert_false(f.is_accepted("tenantZ", "anyone", 0, 50, 1))
    assert_true(f.is_accepted("tenantZ", "anyone", 0, 51, 1))
    f.revoke_global(Int64(10))
    assert_equal(f.global_floor_issued_at_s, Int64(50))


# --------------------------------------------------------------------------
# authz: Kleene algebra
# --------------------------------------------------------------------------


def tri_from(code: Int) -> TriValue:
    if code == 0:
        return TriValue.FALSE
    if code == 1:
        return TriValue.UNKNOWN
    return TriValue.TRUE


def test_kleene_tables() raises:
    # F=0 < U=1 < T=2: Kleene AND = min, OR = max in this order; NOT swaps
    # F/T and fixes U; Difference(a,b) = AND(a, NOT b).
    for ai in range(3):
        for bi in range(3):
            var a = tri_from(ai)
            var b = tri_from(bi)
            assert_equal(
                tri_and(a, b).code, UInt8(ai if ai < bi else bi)
            )
            assert_equal(
                tri_or(a, b).code, UInt8(ai if ai > bi else bi)
            )
            assert_equal(
                tri_difference(a, b).code,
                tri_and(a, tri_not(b)).code,
            )
    assert_equal(tri_not(TriValue.FALSE).code, UInt8(2))
    assert_equal(tri_not(TriValue.TRUE).code, UInt8(0))
    assert_equal(tri_not(TriValue.UNKNOWN).code, UInt8(1))


# --------------------------------------------------------------------------
# authz: positive-cycle LFP order independence (s4.4 shape)
# --------------------------------------------------------------------------


def _cycle_core() raises -> AuthzCore:
    # Views: 0=owner relation (direct self), 1=b (computed a),
    #        2=a (computed b | owner)
    var core = AuthzCore()
    var owner_view = core.new_view()
    var b_view = core.new_view()
    var a_view = core.new_view()
    core.set_root(owner_view, core.node_direct(owner_view))
    core.set_root(b_view, core.node_computed(a_view))
    var a_root = core.node_union(
        [core.node_computed(b_view), core.node_computed(owner_view)]
    )
    core.set_root(a_view, a_root)
    core.add_tuple(
        "tenantA",
        "document",
        "doc1",
        owner_view,
        SubjectRef.user("user", "alice"),
    )
    assert_equal(core.freeze(), 0)
    return core^


def test_positive_cycle_order_independence() raises:
    var alice = SubjectRef.user("user", "alice")
    var attrs = List[AttrEntry]()
    # Order 1: check(a) then check(b) on the SAME core instance.
    var core1 = _cycle_core()
    var a_view = 2
    var b_view = 1
    assert_true(core1.check("tenantA", alice, a_view, "document", "doc1", attrs).is_allow())
    assert_true(core1.check("tenantA", alice, b_view, "document", "doc1", attrs).is_allow())
    # Order 2 (fresh core): check(b) then check(a).
    var core2 = _cycle_core()
    assert_true(core2.check("tenantA", alice, b_view, "document", "doc1", attrs).is_allow())
    assert_true(core2.check("tenantA", alice, a_view, "document", "doc1", attrs).is_allow())
    # Bob has no owner tuple: cycles without ground truth stay False in
    # both orders (no grant from a positive cycle alone).
    var bob = SubjectRef.user("user", "bob")
    assert_false(core1.check("tenantA", bob, a_view, "document", "doc1", attrs).is_allow())
    assert_false(core1.check("tenantA", bob, b_view, "document", "doc1", attrs).is_allow())
    assert_false(core2.check("tenantA", bob, b_view, "document", "doc1", attrs).is_allow())
    assert_false(core2.check("tenantA", bob, a_view, "document", "doc1", attrs).is_allow())


def test_freeze_negative_cycles() raises:
    # a: Difference(b, a); b: a  -> negative self-edge => SW511
    var c1 = AuthzCore()
    var a1 = c1.new_view()
    var b1 = c1.new_view()
    c1.set_root(b1, c1.node_computed(a1))
    var diff = c1.node_difference(c1.node_computed(b1), c1.node_computed(a1))
    c1.set_root(a1, diff)
    assert_equal(c1.freeze(), SW511)
    assert_false(c1.frozen)

    # a: !b; b: a -> cycle through Not => SW511
    var c2 = AuthzCore()
    var a2 = c2.new_view()
    var b2 = c2.new_view()
    c2.set_root(b2, c2.node_computed(a2))
    c2.set_root(a2, c2.node_not(c2.node_computed(b2)))
    assert_equal(c2.freeze(), SW511)

    # a: !a (direct self-negation) => SW511
    var c3 = AuthzCore()
    var a3 = c3.new_view()
    c3.set_root(a3, c3.node_not(c3.node_computed(a3)))
    assert_equal(c3.freeze(), SW511)

    # Positive cycle freezes fine (counterexample shape).
    var c4 = _cycle_core()
    assert_true(c4.frozen)


# --------------------------------------------------------------------------
# authz: deny override, indeterminate deny guard, tenant isolation
# --------------------------------------------------------------------------


def _attrs(var pairs: List[AttrEntry]) -> List[AttrEntry]:
    return pairs^


def test_deny_override_and_indeterminate_guard() raises:
    var core = AuthzCore()
    var guard_view = core.new_view()
    core.set_root(guard_view, core.node_predicate("blocked"))
    var allow_root = core.node_const(True)
    var perm = core.add_permission(allow_root, [guard_view])
    assert_equal(core.freeze(), 0)
    var alice = SubjectRef.user("user", "alice")

    # guard explicitly False -> allow stands.
    var d_clear = core.check(
        "tenantA", alice, perm, "document", "doc1",
        _attrs([AttrEntry("blocked", TriValue.FALSE)]),
    )
    assert_true(d_clear.is_allow())

    # guard True -> deny overrides unconditional allow.
    var d_hit = core.check(
        "tenantA", alice, perm, "document", "doc1",
        _attrs([AttrEntry("blocked", TriValue.TRUE)]),
    )
    assert_equal(d_hit.kind, DECISION_DENY)
    assert_equal(d_hit.reason, REASON_DENY_GUARD)

    # guard missing (Unknown) -> MUST fail closed (Deny), never Allow.
    var d_unknown = core.check(
        "tenantA", alice, perm, "document", "doc1", _attrs([]),
    )
    assert_false(d_unknown.is_allow())
    assert_equal(d_unknown.kind, DECISION_DENY)
    assert_equal(d_unknown.reason, REASON_DENY_INDETERMINATE)

    # guard explicitly Unknown -> same fail-closed Deny.
    var d_explicit = core.check(
        "tenantA", alice, perm, "document", "doc1",
        _attrs([AttrEntry("blocked", TriValue.UNKNOWN)]),
    )
    assert_equal(d_explicit.kind, DECISION_DENY)
    assert_equal(d_explicit.reason, REASON_DENY_INDETERMINATE)


def test_allow_indeterminate_and_default_deny() raises:
    var core = AuthzCore()
    var perm = core.add_view(core.node_predicate("flag"))
    var never = core.add_view(core.node_const(False))
    assert_equal(core.freeze(), 0)
    var alice = SubjectRef.user("user", "alice")

    var missing = core.check("t", alice, perm, "document", "d", _attrs([]))
    assert_equal(missing.kind, DECISION_INDETERMINATE)
    var no_grant = core.check(
        "t", alice, perm, "document", "d",
        _attrs([AttrEntry("flag", TriValue.FALSE)]),
    )
    assert_equal(no_grant.kind, DECISION_DENY)
    assert_equal(no_grant.reason, REASON_NO_GRANT)
    var granted = core.check(
        "t", alice, perm, "document", "d",
        _attrs([AttrEntry("flag", TriValue.TRUE)]),
    )
    assert_true(granted.is_allow())
    var denied = core.check("t", alice, never, "document", "d", _attrs([]))
    assert_equal(denied.kind, DECISION_DENY)
    # Unknown action view -> Indeterminate (never Allow).
    var unknown = core.check("t", alice, 999, "document", "d", _attrs([]))
    assert_equal(unknown.kind, DECISION_INDETERMINATE)


def test_not_frozen_fails_closed() raises:
    var core = AuthzCore()
    var perm = core.add_view(core.node_const(True))
    var alice = SubjectRef.user("user", "alice")
    var d = core.check("t", alice, perm, "document", "d", _attrs([]))
    assert_equal(d.kind, DECISION_INDETERMINATE)
    assert_equal(d.reason, REASON_NOT_FROZEN)


def test_tenant_isolation() raises:
    var core = AuthzCore()
    var owner_view = core.new_view()
    core.set_root(owner_view, core.node_direct(owner_view))
    var read_root = core.node_computed(owner_view)
    var read_perm = core.add_view(read_root)
    assert_equal(core.freeze(), 0)
    var alice = SubjectRef.user("user", "alice")
    # Same (type,id) in tenantB must never match tenantA's tuple.
    core.add_tuple(
        "tenantB", "document", "doc1", owner_view,
        SubjectRef.user("user", "alice"),
    )
    var cross = core.check(
        "tenantA", alice, read_perm, "document", "doc1", _attrs([])
    )
    assert_false(cross.is_allow())
    var own = core.check(
        "tenantB", alice, read_perm, "document", "doc1", _attrs([])
    )
    assert_true(own.is_allow())
    # And filter admits must respect tenant the same way.
    var plan = core.filter("tenantA", alice, read_perm, "document")
    assert_false(
        core.filter_admits(plan, "tenantA", alice, "document", "doc1", _attrs([]))
    )
    assert_true(
        core.filter_admits(plan, "tenantB", alice, "document", "doc1", _attrs([]))
    )


# --------------------------------------------------------------------------
# authz: userset membership + TupleToUserset
# --------------------------------------------------------------------------


def test_userset_and_ttu() raises:
    # group#member contains alice; document#owner admits group#member
    # userset; document read = owner | parent->viewer.
    var core = AuthzCore()
    var member_rel = core.new_view()      # 0 group member relation view
    var owner_rel = core.new_view()       # 1 document owner relation view
    var parent_rel = core.new_view()      # 2 document parent relation view
    var viewer_rel = core.new_view()      # 3 folder viewer relation view
    core.set_root(member_rel, core.node_direct(member_rel))
    core.set_root(owner_rel, core.node_direct(owner_rel))
    core.set_root(parent_rel, core.node_direct(parent_rel))
    core.set_root(viewer_rel, core.node_direct(viewer_rel))
    var read_root = core.node_union([
        core.node_computed(owner_rel),
        core.node_ttu(parent_rel, viewer_rel),
    ])
    var read_perm = core.add_view(read_root)
    assert_equal(core.freeze(), 0)
    var alice = SubjectRef.user("user", "alice")
    var bob = SubjectRef.user("user", "bob")

    # doc1 owned by group g1#member (alice in g1) -> alice allowed, bob not.
    core.add_tuple(
        "t", "document", "doc1", owner_rel,
        SubjectRef.userset("group", "g1", member_rel),
    )
    core.add_tuple(
        "t", "group", "g1", member_rel, SubjectRef.user("user", "alice")
    )
    assert_true(core.check("t", alice, read_perm, "document", "doc1", _attrs([])).is_allow())
    assert_false(core.check("t", bob, read_perm, "document", "doc1", _attrs([])).is_allow())

    # doc2: parent folder f1, alice is folder viewer -> TTU allows alice.
    core.add_tuple(
        "t", "document", "doc2", parent_rel, SubjectRef.user("folder", "f1")
    )
    core.add_tuple(
        "t", "folder", "f1", viewer_rel, SubjectRef.user("user", "alice")
    )
    assert_true(core.check("t", alice, read_perm, "document", "doc2", _attrs([])).is_allow())
    assert_false(core.check("t", bob, read_perm, "document", "doc2", _attrs([])).is_allow())

    # Public tuple: explicit public grant admits anyone on doc3.
    core.add_tuple(
        "t", "document", "doc3", owner_rel, SubjectRef.public("document")
    )
    assert_true(core.check("t", bob, read_perm, "document", "doc3", _attrs([])).is_allow())


# --------------------------------------------------------------------------
# filter plans: collapse rules + unrepresentable-under-negation widening
# --------------------------------------------------------------------------


def test_filter_collapse_rules() raises:
    var alice = SubjectRef.user("user", "alice")
    var attrs = _attrs([])

    # Provably unconditional (exact const true, no deny) -> AlwaysAllow.
    var c1 = AuthzCore()
    var p1 = c1.add_view(c1.node_const(True))
    assert_equal(c1.freeze(), 0)
    var plan_allow = c1.filter("t", alice, p1, "document")
    assert_equal(plan_allow.kind, PLAN_ALWAYS_ALLOW)
    assert_true(c1.filter_admits(plan_allow, "t", alice, "document", "d", attrs))

    # Provably empty -> AlwaysDeny.
    var c2 = AuthzCore()
    var p2 = c2.add_view(c2.node_const(False))
    assert_equal(c2.freeze(), 0)
    var plan_deny = c2.filter("t", alice, p2, "document")
    assert_equal(plan_deny.kind, PLAN_ALWAYS_DENY)
    assert_false(c2.filter_admits(plan_deny, "t", alice, "document", "d", attrs))

    # Unrepresentable subtree under Not (positive cycle through computed
    # views): MUST widen to Conditional(Const(true), Superset), and MUST
    # NEVER emit AlwaysAllow (which carries no post-check obligation).
    var c3 = AuthzCore()
    var x = c3.new_view()
    var y = c3.new_view()
    c3.set_root(x, c3.node_computed(y))
    c3.set_root(y, c3.node_computed(x))
    var perm3 = c3.add_view(c3.node_not(c3.node_computed(x)))
    assert_equal(c3.freeze(), 0)
    var plan3 = c3.filter("t", alice, perm3, "document")
    assert_false(plan3.kind == PLAN_ALWAYS_ALLOW)
    assert_equal(plan3.kind, PLAN_CONDITIONAL)
    assert_equal(plan3.completeness, COMPLETENESS_SUPERSET)
    assert_equal(plan3.nodes[plan3.root].kind, FILTER_CONST)
    assert_true(plan3.nodes[plan3.root].bool_value)
    # Soundness on the widened plan: check cycle is False, Not -> True
    # (Allow), and the widened filter admits.
    var dec3 = c3.check("t", alice, perm3, "document", "d", attrs)
    assert_true(dec3.is_allow())
    assert_true(c3.filter_admits(plan3, "t", alice, "document", "d", attrs))


# --------------------------------------------------------------------------
# filter soundness: exhaustive 3^5 Kleene enumeration
#
# read = (owner_user | owner_userset | viewer_public)
#        AND NOT(archived & !admin)
#
# Tuple leaves (ou/osu/vp) are two-valued facts realized by tuple
# presence/absence; attr leaves (archived/admin) range over all three
# Kleene values. For every assignment: check==Allow => filter admits,
# and the plan is always Conditional(Superset) -- never AlwaysAllow.
# --------------------------------------------------------------------------


def _read_core(
    ou: Bool, osu: Bool, vp: Bool
) raises -> AuthzCore:
    var core = AuthzCore()
    var owner_rel = core.new_view()    # 0
    var member_rel = core.new_view()   # 1
    var viewer_rel = core.new_view()   # 2
    core.set_root(owner_rel, core.node_direct(owner_rel))
    core.set_root(member_rel, core.node_direct(member_rel))
    core.set_root(viewer_rel, core.node_direct(viewer_rel))
    var allow_nodes = List[Int]()
    allow_nodes.append(core.node_computed(owner_rel))
    allow_nodes.append(core.node_computed(viewer_rel))
    var allow_root = core.node_union(allow_nodes^)
    var archived = core.node_predicate("archived")
    var admin = core.node_predicate("admin")
    var deny_root = core.node_intersection([archived, core.node_not(admin)])
    var deny_view = core.new_view()
    core.set_root(deny_view, deny_root)
    var perm = core.add_permission(allow_root, [deny_view])
    assert_equal(core.freeze(), 0)
    if ou:
        core.add_tuple(
            "tenantA", "document", "doc1", owner_rel,
            SubjectRef.user("user", "alice"),
        )
    if osu:
        core.add_tuple(
            "tenantA", "document", "doc1", owner_rel,
            SubjectRef.userset("group", "g1", member_rel),
        )
        core.add_tuple(
            "tenantA", "group", "g1", member_rel,
            SubjectRef.user("user", "alice"),
        )
    if vp:
        core.add_tuple(
            "tenantA", "document", "doc1", viewer_rel,
            SubjectRef.public("document"),
        )
    _ = perm
    return core^


def test_filter_soundness_exhaustive() raises:
    var alice = SubjectRef.user("user", "alice")
    var allow_count = 0
    var admit_count = 0
    for code in range(243):
        var digits = List[Int]()
        var rem = code
        for _ in range(5):
            digits.append(rem % 3)
            rem = rem // 3
        # digits: [ou, osu, vp, archived, admin] each in {0,1,2}
        var ou = digits[0] == 2
        var osu = digits[1] == 2
        var vp = digits[2] == 2
        var archived = tri_from(digits[3])
        var admin = tri_from(digits[4])
        var core = _read_core(ou, osu, vp)
        var perm = len(core.views) - 1  # permission is the last view added
        var attrs = _attrs([
            AttrEntry("archived", archived),
            AttrEntry("admin", admin),
        ])
        var plan = core.filter("tenantA", alice, perm, "document")
        # The deny guard uses nullable attrs under negation: the plan
        # must widen to Superset and must never collapse to AlwaysAllow.
        assert_false(plan.kind == PLAN_ALWAYS_ALLOW)
        assert_equal(plan.kind, PLAN_CONDITIONAL)
        assert_equal(plan.completeness, COMPLETENESS_SUPERSET)
        var decision = core.check(
            "tenantA", alice, perm, "document", "doc1", attrs
        )
        var admits = core.filter_admits(
            plan, "tenantA", alice, "document", "doc1", attrs
        )
        if decision.is_allow():
            allow_count += 1
            # Soundness (no false negatives): every allowed row admitted.
            assert_true(admits)
        if admits:
            admit_count += 1
    # Non-vacuous: some assignments allow, and the Superset filter admits
    # strictly more rows than check allows (Unknown deny-guard cases).
    assert_true(allow_count > 0)
    assert_true(admit_count > allow_count)


def main() raises:
    test_ct_eq()
    test_secret_bytes()
    test_revocation_skew_eviction()
    test_revocation_expired_reclaim_and_monotonic()
    test_kleene_tables()
    test_positive_cycle_order_independence()
    test_freeze_negative_cycles()
    test_deny_override_and_indeterminate_guard()
    test_allow_indeterminate_and_default_deny()
    test_not_frozen_fails_closed()
    test_tenant_isolation()
    test_userset_and_ttu()
    test_filter_collapse_rules()
    test_filter_soundness_exhaustive()
    print("auth core tests passed")
