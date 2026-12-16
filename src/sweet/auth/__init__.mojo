"""Sweet Auth core: constant-time crypto, secret zeroization, revocation,
and the unified authorization engine (AUTH-09/11/12).

Import boundary (design §5): ``authz`` consumes verified identity values
but identity code never imports the authorization engine; this package
init only re-exports the three core modules for callers.
"""

from .crypto import (
    SecretBytes,
    ct_eq,
    ct_eq_str,
    ct_select,
    value_barrier,
    volatile_zero_span,
)
from .revocation import (
    BUCKET_WAYS,
    NO_FLOOR,
    RevocationFilter,
    SubjectWatermark,
    TenantBucket,
)
from .authz import (
    AuthzCore,
    AttrEntry,
    Decision,
    FilterPlan,
    RelationTuple,
    SubjectRef,
    TriValue,
    tri_and,
    tri_difference,
    tri_not,
    tri_or,
    PLAN_ALWAYS_ALLOW,
    PLAN_ALWAYS_DENY,
    PLAN_CONDITIONAL,
    PLAN_UNSUPPORTED,
    COMPLETENESS_EXACT,
    COMPLETENESS_SUPERSET,
    DECISION_ALLOW,
    DECISION_DENY,
    DECISION_INDETERMINATE,
    SW511,
)
