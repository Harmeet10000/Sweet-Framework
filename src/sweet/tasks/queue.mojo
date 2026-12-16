"""Store protocol. All time values are milliseconds."""


@fieldwise_init
struct LocalReceipt(ImplicitlyCopyable):
    """At most once. Lost on process exit."""

    var job_id: Int


@fieldwise_init
struct CommittedReceipt(ImplicitlyCopyable):
    var job_id: Int
    var commit_epoch: Int


@fieldwise_init
struct Lease(Copyable):
    var job_id: Int
    var lease_epoch: Int
    var deadline_mono: Int
    var payload: List[UInt8]
