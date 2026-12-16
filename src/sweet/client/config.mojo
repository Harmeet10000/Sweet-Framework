# HTTP client configuration primitives.

struct ClientConfig(Copyable):
    var connect_timeout_ms: Int
    var request_timeout_ms: Int
    var idle_timeout_ms: Int
    var dns_timeout_ms: Int
    var max_connections_per_host: Int
    var max_pending_requests_per_host: Int
    var max_pipelined_requests: Int
    var enable_pipelining: Bool
    var enable_http2: Bool
    var follow_redirects: Bool

    def __init__(
        out self,
        connect_timeout_ms: Int = 1_000,
        request_timeout_ms: Int = 5_000,
        idle_timeout_ms: Int = 30_000,
        dns_timeout_ms: Int = 500,
        max_connections_per_host: Int = 8,
        max_pending_requests_per_host: Int = 64,
        max_pipelined_requests: Int = 4,
        enable_pipelining: Bool = False,
        enable_http2: Bool = False,
        follow_redirects: Bool = False,
    ):
        self.connect_timeout_ms = connect_timeout_ms
        self.request_timeout_ms = request_timeout_ms
        self.idle_timeout_ms = idle_timeout_ms
        self.dns_timeout_ms = dns_timeout_ms
        self.max_connections_per_host = max_connections_per_host
        self.max_pending_requests_per_host = max_pending_requests_per_host
        self.max_pipelined_requests = max_pipelined_requests
        self.enable_pipelining = enable_pipelining
        self.enable_http2 = enable_http2
        self.follow_redirects = follow_redirects


struct PoolConfig(Copyable):
    var max_connections_per_host: Int
    var idle_timeout_ms: Int
    var max_pending_requests: Int
    var cleanup_interval_ms: Int

    def __init__(
        out self,
        max_connections_per_host: Int = 8,
        idle_timeout_ms: Int = 30_000,
        max_pending_requests: Int = 64,
        cleanup_interval_ms: Int = 5_000,
    ):
        self.max_connections_per_host = max_connections_per_host
        self.idle_timeout_ms = idle_timeout_ms
        self.max_pending_requests = max_pending_requests
        self.cleanup_interval_ms = cleanup_interval_ms


struct DNSConfig(Copyable):
    var default_ttl_seconds: Int
    var negative_ttl_seconds: Int
    var max_cache_size: Int
    var resolution_timeout_ms: Int

    def __init__(
        out self,
        default_ttl_seconds: Int = 60,
        negative_ttl_seconds: Int = 10,
        max_cache_size: Int = 128,
        resolution_timeout_ms: Int = 500,
    ):
        self.default_ttl_seconds = default_ttl_seconds
        self.negative_ttl_seconds = negative_ttl_seconds
        self.max_cache_size = max_cache_size
        self.resolution_timeout_ms = resolution_timeout_ms


@fieldwise_init
struct BinaryIP(Copyable, ImplicitlyCopyable):
    """Network-order words. IPv4 occupies the low 32 bits."""
    var high: UInt64
    var low: UInt64
    var v6: Bool

    @staticmethod
    def ipv4(addr: UInt32) -> Self:
        return Self(0, UInt64(addr), False)

    def canonical(self) -> Self:
        if self.v6:
            if self.high == 0 and self.low <= 1:
                return self
            var prefix = self.low >> 32
            if (self.high == 0 and (prefix == 0 or prefix == 65535)) or (
                self.high == 0x0064FF9B00000000 and prefix == 0
            ):
                return Self.ipv4(UInt32(self.low))
            if self.high >> 48 == 0x2002:
                return Self.ipv4(UInt32(self.high >> 16))
        return self


def _prefix(a: UInt64, b: UInt64, bits: Int) -> Bool:
    return bits == 0 or ((a ^ b) >> UInt64(64 - bits)) == 0


@fieldwise_init
struct CIDR(Copyable):
    var network: BinaryIP
    var bits: Int

    def contains(self, ip: BinaryIP) -> Bool:
        if self.network.v6 != ip.v6 or self.bits < 0:
            return False
        if not ip.v6:
            return self.bits <= 32 and _prefix(ip.low, self.network.low, self.bits + 32)
        if self.bits <= 64:
            return _prefix(ip.high, self.network.high, self.bits)
        return self.bits <= 128 and ip.high == self.network.high and _prefix(
            ip.low, self.network.low, self.bits - 64
        )


@fieldwise_init
struct EgressPolicy(Copyable):
    var exceptions: List[CIDR]

    @staticmethod
    def PublicOnly() -> Self:
        return Self([])

    @staticmethod
    def AllowInternal(var networks: List[CIDR]) -> Self:
        return Self(networks^)


def validate_egress_ip(address: BinaryIP, policy: EgressPolicy) -> Bool:
    """SW323. Fail closed for malformed IPv4 and Teredo relays."""
    if not address.v6 and (address.high != 0 or address.low > 0xFFFFFFFF):
        return False
    var ip = address.canonical()
    if ip.v6:
        if ip.high >> 32 == 0x20010000:
            return False
        if ip.high >> 61 == 1 and ip.high >> 32 != 0x20010DB8:
            return True
    else:
        var n = ip.low
        if not (
            n >> 24 == 0 or n >> 24 == 10 or n >> 24 == 127
            or n >> 22 == 0x191 or n >> 16 == 0xA9FE
            or n >> 20 == 0xAC1 or n >> 16 == 0xC0A8
            or n >> 24 >= 224 or n >> 8 == 0xC00000
            or n >> 8 == 0xC00002 or n >> 17 == 0x6309
            or n >> 8 == 0xC63364 or n >> 8 == 0xCB0071
        ):
            return True
    for network in policy.exceptions:
        if network.contains(ip):
            return True
    return False
