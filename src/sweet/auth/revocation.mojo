"""Core-local revocation filter: subject watermarks + skew-dominated
tenant timestamp floor eviction (AUTH-09, design §3.4).

Bucketing in this core is *per tenant*: each tenant owns a 4-way bucket of
subject watermark slots. (The full design hashes domain-separated keys via
BLAKE2b-128 into global set-associative buckets; a per-tenant bucket keeps
the saturation/eviction semantics identical while making the tenant floor
structurally local -- there is no path by which one tenant's eviction can
touch another tenant's slots or floor.)
"""

from std.collections import Optional


comptime BUCKET_WAYS = 4
comptime NO_FLOOR = Int64(-4503599627370496)  # -2^52 sentinel: no floor yet


@fieldwise_init
struct SubjectWatermark(ImplicitlyCopyable, Equatable):
    var subject: String
    var issuer_id: UInt16
    var min_issued_at_s: Int64
    var min_auth_ver: UInt32
    var expires_at_s: Int64

    def __eq__(self, other: Self) -> Bool:
        return (
            self.subject == other.subject
            and self.issuer_id == other.issuer_id
            and self.min_issued_at_s == other.min_issued_at_s
            and self.min_auth_ver == other.min_auth_ver
            and self.expires_at_s == other.expires_at_s
        )


struct TenantBucket(Movable):
    var tenant: String
    var slots: List[Optional[SubjectWatermark]]
    var floor_issued_at_s: Int64

    def __init__(out self, tenant: String):
        self.tenant = tenant
        self.slots = List[Optional[SubjectWatermark]](capacity=BUCKET_WAYS)
        for _ in range(BUCKET_WAYS):
            self.slots.append(None)
        self.floor_issued_at_s = NO_FLOOR

    def find(self, subject: String, issuer_id: UInt16) -> Int:
        """Slot index holding (subject, issuer), else -1."""
        for i in range(BUCKET_WAYS):
            var slot = self.slots[i]
            if slot:
                var w = slot.value()
                if w.subject == subject and w.issuer_id == issuer_id:
                    return i
        return -1

    def free_slot(self) -> Int:
        for i in range(BUCKET_WAYS):
            if not self.slots[i]:
                return i
        return -1

    def expired_slot(self, now_s: Int64) -> Int:
        """First slot whose watermark is expired at ``now_s`` (lossless
        reclaim: an expired watermark rejects nothing, since acceptance
        needs ``now_s < expires_at_s`` tokens to still be live)."""
        for i in range(BUCKET_WAYS):
            var slot = self.slots[i]
            if slot and now_s >= slot.value().expires_at_s:
                return i
        return -1

    def victim_slot(self) -> Int:
        """argmin(min_issued_at_s) over occupied slots; first wins ties."""
        var best = -1
        var best_issued: Int64 = 0
        for i in range(BUCKET_WAYS):
            var slot = self.slots[i]
            if slot:
                var issued = slot.value().min_issued_at_s
                if best < 0 or issued < best_issued:
                    best = i
                    best_issued = issued
        return best


struct RevocationFilter(Movable):
    var buckets: List[TenantBucket]
    var global_floor_issued_at_s: Int64
    var max_clock_skew_s: Int64

    def __init__(out self, max_clock_skew_s: Int64):
        self.buckets = List[TenantBucket]()
        self.global_floor_issued_at_s = NO_FLOOR
        self.max_clock_skew_s = max_clock_skew_s

    # -- bucket helpers ----------------------------------------------------

    def _bucket_index(self, tenant: String) -> Int:
        for i in range(len(self.buckets)):
            if self.buckets[i].tenant == tenant:
                return i
        return -1

    def _bucket_mut(mut self, tenant: String) -> Int:
        """Index of tenant's bucket, creating it if absent."""
        var idx = self._bucket_index(tenant)
        if idx >= 0:
            return idx
        self.buckets.append(TenantBucket(tenant))
        return len(self.buckets) - 1

    # -- queries -------------------------------------------------------------

    def tenant_floor(self, tenant: String) -> Int64:
        """Tenant timestamp floor, or NO_FLOOR if none was ever promoted."""
        var idx = self._bucket_index(tenant)
        if idx < 0:
            return NO_FLOOR
        return self.buckets[idx].floor_issued_at_s

    def subject_watermark(
        self, tenant: String, subject: String, issuer_id: UInt16
    ) -> Optional[SubjectWatermark]:
        var idx = self._bucket_index(tenant)
        if idx < 0:
            return None
        var slot = self.buckets[idx].find(subject, issuer_id)
        if slot < 0:
            return None
        return self.buckets[idx].slots[slot].copy()

    def is_accepted(
        self,
        tenant: String,
        subject: String,
        issuer_id: UInt16,
        issued_at_s: Int64,
        auth_ver: UInt32,
    ) -> Bool:
        """Strict floor + subject watermark check (AUTH-09).

        Accepts iff ``issued_at_s > max(tenant_floor, global_floor)`` and,
        when a watermark for (tenant, issuer, subject) is present,
        ``issued_at_s > entry.min_issued_at_s`` and
        ``auth_ver >= entry.min_auth_ver``. The strict ``>`` on timestamps
        closes the same-tick boundary race: a token issued exactly at the
        floor is rejected.
        """
        var floor = self.global_floor_issued_at_s
        var idx = self._bucket_index(tenant)
        if idx >= 0 and self.buckets[idx].floor_issued_at_s > floor:
            floor = self.buckets[idx].floor_issued_at_s
        if not (issued_at_s > floor):
            return False
        if idx >= 0:
            var slot = self.buckets[idx].find(subject, issuer_id)
            if slot >= 0:
                var w = self.buckets[idx].slots[slot].value()
                if not (issued_at_s > w.min_issued_at_s):
                    return False
                if auth_ver < w.min_auth_ver:
                    return False
        return True

    # -- writes --------------------------------------------------------------

    def revoke_subject(
        mut self,
        tenant: String,
        subject: String,
        issuer_id: UInt16,
        min_issued_at_s: Int64,
        min_auth_ver: UInt32,
        expires_at_s: Int64,
        now_s: Int64,
    ):
        """Insert or strengthen a subject watermark.

        Slot choice: existing entry (strengthen monotonically) -> free
        slot -> expired slot (``now_s >= expires_at_s``, lossless) ->
        eviction. Eviction picks ``argmin(min_issued_at_s)`` and promotes
        the tenant *timestamp* floor to
        ``max(floor, victim.min_issued_at_s, now_s + max_clock_skew_s)``.

        Anti-lockout invariant: ``victim.min_auth_ver`` is *never* promoted
        anywhere -- this struct has no auth_ver floor field, so the
        promotion is structurally unrepresentable. It is sound because
        issuance reads primary ``auth_ver`` and AUTH-03 rejects tokens with
        ``issued_at_s > now_s + max_clock_skew_s``: any token carrying a
        stale ``auth_ver < victim.min_auth_ver`` was minted at
        ``issued_at_s <= now_s + max_clock_skew_s <= promoted_floor`` and
        stays rejected by the strict ``>`` floor test, while innocent
        subjects refresh with ``issued_at_s > floor`` and their own (low)
        ``auth_ver``.
        """
        var bidx = self._bucket_mut(tenant)
        var existing = self.buckets[bidx].find(subject, issuer_id)
        if existing >= 0:
            var old = self.buckets[bidx].slots[existing].value()
            var raised_issued = (
                min_issued_at_s if min_issued_at_s > old.min_issued_at_s
                else old.min_issued_at_s
            )
            var raised_ver = (
                min_auth_ver if min_auth_ver > old.min_auth_ver
                else old.min_auth_ver
            )
            var raised_exp = (
                expires_at_s if expires_at_s > old.expires_at_s
                else old.expires_at_s
            )
            self.buckets[bidx].slots[existing] = SubjectWatermark(
                subject, issuer_id, raised_issued, raised_ver, raised_exp
            )
            return

        var entry = SubjectWatermark(
            subject, issuer_id, min_issued_at_s, min_auth_ver, expires_at_s
        )
        var free = self.buckets[bidx].free_slot()
        if free >= 0:
            self.buckets[bidx].slots[free] = entry
            return
        var expired = self.buckets[bidx].expired_slot(now_s)
        if expired >= 0:
            self.buckets[bidx].slots[expired] = entry
            return

        # Saturated with live watermarks: skew-dominated eviction.
        var victim = self.buckets[bidx].victim_slot()
        var victim_issued = (
            self.buckets[bidx].slots[victim].value().min_issued_at_s
        )
        var promoted = now_s + self.max_clock_skew_s
        if victim_issued > promoted:
            promoted = victim_issued
        if self.buckets[bidx].floor_issued_at_s > promoted:
            promoted = self.buckets[bidx].floor_issued_at_s
        self.buckets[bidx].floor_issued_at_s = promoted
        self.buckets[bidx].slots[victim] = entry

    def revoke_global(mut self, floor_issued_at_s: Int64):
        """Monotonically raise the global timestamp floor."""
        if floor_issued_at_s > self.global_floor_issued_at_s:
            self.global_floor_issued_at_s = floor_issued_at_s
