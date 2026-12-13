# DNS foundation for the HTTP client slice.

from sweet.client.config import DNSConfig
from sweet.platform.linux import ipv4, now_ms
from sweet.client.dns_wire import lookup
from sweet.core.error import Error


struct DNSEntry(Copyable):
    var hostname: String
    var addresses: List[String]
    var ttl_seconds: Int
    var cached_at_ms: Int
    var last_accessed_at_ms: Int
    var negative: Bool

    def __init__(
        out self,
        hostname: String,
        addresses: List[String],
        ttl_seconds: Int = 60,
        cached_at_ms: Int = 0,
        negative: Bool = False,
    ):
        self.hostname = hostname
        self.addresses = addresses.copy()
        self.ttl_seconds = ttl_seconds
        self.cached_at_ms = cached_at_ms
        self.last_accessed_at_ms = cached_at_ms
        self.negative = negative

    def is_expired(self, now_ms: Int) -> Bool:
        return now_ms - self.cached_at_ms >= self.ttl_seconds * 1000


struct DNSResolver:
    var cache: List[DNSEntry]
    var config: DNSConfig
    var peer: String
    var port: Int

    def __init__(out self, config: DNSConfig = DNSConfig()):
        self.cache = List[DNSEntry]()
        self.config = config.copy()
        self.peer = ""
        self.port = 53

    def configure(mut self, peer: String, port: Int = 53) raises Error:
        if ipv4(peer) < 0 or not 1 <= port <= 65535:
            raise Error("Invalid recursive resolver")
        self.cache.clear()
        self.peer = peer
        self.port = port

    def resolve_until(
        mut self, hostname: String, deadline: Int, kind: Int = 1
    ) raises Error -> List[String]:
        if kind != 1 and kind != 28:
            raise Error("Unsupported DNS record type")
        var name = hostname.lower()
        var key = name if kind == 1 else "AAAA:" + name
        var now = now_ms()
        if now >= deadline:
            raise Error("DNS deadline exceeded")
        if kind == 28 and name == "localhost":
            var loopback = List[String]()
            loopback.append("::1")
            return loopback^
        var cached = self.resolve(key, now)
        if len(cached) or self.find_entry_index(key) >= 0:
            return cached^
        if self.peer == "":
            raise Error(
                "SW302 unsupported_capability dns.resolver on linux-64."
                " Configure DNSResolver.configure"
            )
        var answer = lookup(
            self.peer,
            self.port,
            name,
            kind,
            min(deadline, now + self.config.resolution_timeout_ms),
        )
        if self.config.max_cache_size > 0:
            if answer.negative and self.config.negative_ttl_seconds > 0:
                self.resolve_negative(key, now)
            elif answer.ttl > 0 and len(answer.addresses):
                self.put(key, answer.addresses, answer.ttl, now)
        return answer.addresses.copy()

    def find_entry_index(self, hostname: String) -> Int:
        for i in range(len(self.cache)):
            if self.cache[i].hostname == hostname:
                return i
        return -1

    def touch_entry(mut self, index: Int, now_ms: Int):
        var entry = self.cache[index].copy()
        entry.last_accessed_at_ms = now_ms
        self.cache[index] = entry.copy()

    def evict_lru_if_needed(mut self):
        if len(self.cache) < self.config.max_cache_size:
            return
        if len(self.cache) == 0:
            return
        var oldest_index = 0
        var oldest_access = self.cache[0].last_accessed_at_ms
        for i in range(1, len(self.cache)):
            if self.cache[i].last_accessed_at_ms < oldest_access:
                oldest_access = self.cache[i].last_accessed_at_ms
                oldest_index = i
        _ = self.cache.pop(oldest_index)

    def resolve(mut self, hostname: String, now_ms: Int = 0) -> List[String]:
        var existing_index = self.find_entry_index(hostname)
        if existing_index >= 0:
            if not self.cache[existing_index].is_expired(now_ms):
                self.touch_entry(existing_index, now_ms)
                return self.cache[existing_index].addresses.copy()
            _ = self.cache.pop(existing_index)

        var fallback = List[String]()
        if hostname == "localhost":
            fallback.append("127.0.0.1")
        elif ipv4(hostname) >= 0:
            fallback.append(hostname)
        else:
            # An unconfigured resolver has no result. Never cache an invented answer.
            return fallback^

        if self.config.max_cache_size <= 0:
            return fallback^
        self.evict_lru_if_needed()
        self.cache.append(
            DNSEntry(
                hostname, fallback, self.config.default_ttl_seconds, now_ms
            )
        )
        return fallback^

    def resolve_negative(mut self, hostname: String, now_ms: Int = 0):
        self.invalidate(hostname)
        if self.config.max_cache_size <= 0:
            return
        self.evict_lru_if_needed()
        var empty = List[String]()
        self.cache.append(
            DNSEntry(
                hostname, empty, self.config.negative_ttl_seconds, now_ms, True
            )
        )

    def put(
        mut self,
        hostname: String,
        addresses: List[String],
        ttl_seconds: Int = 60,
        now_ms: Int = 0,
    ):
        var existing_index = self.find_entry_index(hostname)
        if ttl_seconds <= 0 or self.config.max_cache_size <= 0:
            self.invalidate(hostname)
            return
        var entry = DNSEntry(hostname, addresses, ttl_seconds, now_ms)
        if existing_index >= 0:
            self.cache[existing_index] = entry.copy()
        else:
            self.evict_lru_if_needed()
            self.cache.append(entry.copy())

    def invalidate(mut self, hostname: String):
        var existing_index = self.find_entry_index(hostname)
        if existing_index >= 0:
            _ = self.cache.pop(existing_index)
