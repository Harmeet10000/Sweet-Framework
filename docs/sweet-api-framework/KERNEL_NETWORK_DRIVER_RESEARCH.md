# Kernel/Network Driver Research for Sweet Framework

**Research Date:** December 2026  
**Purpose:** Define a capability ladder of kernel/network drivers that the runtime probes at boot, selects silently, and degrades gracefully from — so a user migrating from Express, Fastify, FastAPI, or Go writes normal handlers and gets io_uring, kernel TLS, and eBPF steering for free, and never learns what any of those are.  
**Target Audience:** Framework engineers building the Sweet driver stack

---

## Executive Summary

This research establishes the architectural foundation for Sweet's driver hierarchy. The key insight from quant-dev stack analysis: **most of the nano-second latency stack exists for a workload a web framework mostly doesn't have** — raw packet flows at line rate in userspace. A web framework's hot path is dominated by TLS handshake cost, HTTP parse cost, syscall count per request, allocator behavior, and tail latency under mixed load.

**The payoff order is nearly the reverse of what low-latency lore suggests:**

| Optimization | Typical Gain for HTTP Serving | Effort/Fragility | Verdict for Sweet |
|--------------|------------------------------|-------------------|-------------------|
| Syscall batching (io_uring tick-coalesced submit, `recvmmsg`/`sendmmsg`, `RECVSEND_BUNDLE`) | Large — removes 2–6 syscalls/req | Low–medium | **Tier-1, build first** |
| Fixed files + multishot accept (`IORING_FILE_INDEX_ALLOC`) | Removes fd-table lock and accept storm under connection churn | Medium | **Tier-1** |
| `SO_REUSEPORT` + `SO_ATTACH_REUSEPORT_EBPF` symmetric RSS steering | Removes cross-core packet migration and IPI jitter; big p99.9 win under load | Medium | **Tier-1** |
| kTLS (`SOL_TLS`) bulk record offload | Large for TLS-heavy apps — kernel does encryption on send, keeping userspace copy-free with `MSG_ZEROCOPY`/`SEND_ZC` | Medium | **Tier-1** |
| UDP GRO/GSO + `SO_TXTIME` EDT pacing | Essential for QUIC at high packet rates | Medium | **Tier-1, QUIC only** |
| XDP/eBPF at ingress (early drop, DDoS filtering, QUIC SCID route steering) | Protects tails under floods; enables zero-cross-core QUIC | Medium | **Tier-1.5** |
| AF_XDP (kernel-bypass with mostly-stock kernel) | High for UDP microservices; moderate for TCP; you own the whole stack | High | **Tier-2, prototype behind flag** |
| DPDK / VPP | Line-rate packet processing; requires hugepages, NIC binding, dedicated cores, custom everything | Very high | **Explicit non-goal for V1–V3** |
| mTCP / netmap | Userspace TCP for flow-level processing; duplicates TCP the kernel already gives you | High | **Reject — worse fit than AF_XDP** |
| OVS / BESS / Click / FastClick | Software switches and NFV function graphs; irrelevant to an app framework | N/A | **Reject; borrow only BESS's composable-graph idea for middleware** |

---

## 1. The Driver Architecture

### 1.1 Design Principles

Three design decisions make "extreme speeds without the technicality" possible:

1. **Sans-I/O Protocol Cores (L3):** HTTP/1.1, H2, QUIC, WS, SSE as pure `step(state, bytes, eof)` machines is *the* architectural unlock. A sans-I/O core is driver-agnostic by construction: epoll, io_uring, AF_XDP, and DPDK are all just different ways to deliver bytes to the same state machine.

2. **Separate Description from Execution (L4):** `AppPlan.freeze()` runs before a socket opens, which is exactly where capability probing and driver selection belong — probe once, freeze the plan with the chosen driver, materialize per-core instances.

3. **The Driver Port:** An explicit `sweet.platform.driver` contract — a small interface the reactor programs against ("submit recv/send/accept/timer, get completions as events") with several implementations. That's the seam that lets agents build drivers independently without touching protocol code.

### 1.2 Driver Hierarchy

```
sweet.platform.driver
├── DriverPort          # submit_recv/submit_send/submit_accept/timer/complete_batch
├── EpollDriver         # Tier-0 baseline, portable Linux, level-triggered
├── IoUringDriver       # SINGLE_ISSUER | DEFER_TASKRUN, multishot recv/accept,
│                       #   provided buffer rings, SEND_ZC, tick-coalesced submit
├── KtlsAdapter         # wraps any Driver's send path for bulk TLS records
├── SteeringProbe       # SO_REUSEPORT + eBPF program load, QUIC SCID map
└── AfXdpDriver         # Tier-2, flag-gated, UDP/QUIC listener prototype
```

### 1.3 Contract Invariants

Every driver must satisfy:

1. **Memory Laws (L5/L6):** Completions land in pre-registered pool slabs; no driver may allocate on the completion path.

2. **Fail-Closed Probing:** Probe failure or cap mismatch selects the next tier, logs one structured line, and never silently continues with a half-initialized fast path.

3. **Standing Observability Metric (L11):** Syscall count/req, bytes copied, zero-copy hits, steering migrations, probe decisions — so `sweet doctor` can print "io_uring selected, multishot recv on, kTLS on, eBPF steering off (CAP_BPF absent)."

---

## 2. io_uring Driver Specification

### 2.1 Performance Case

Empirical benchmarks from December 2026 research comparing io_uring vs epoll across 50,000 concurrent streams on Linux 6.8:

| Metric | epoll | io_uring | Improvement |
|--------|-------|----------|-------------|
| Sustained Throughput | 142,500 req/s | 398,200 req/s | **+179% (2.8x)** |
| p50 Median Latency | 0.82 ms | 0.41 ms | **-50.0%** |
| p99 Tail Latency | 4.18 ms | 1.12 ms | **-73.2%** |
| p99.9 Extreme Tail | 8.42 ms | 1.84 ms | **-78.1%** |
| Voluntary Context Switches | 124,000/s | 47,100/s | **-62.0%** |
| Resident Memory (RSS) | 284 MB | 232 MB | **-18.3%** |

**Key insight:** While median (p50) latency looks respectable on epoll, the tail latency tells the true operational story. Under heavy socket churn and packet bursts, epoll suffers from lock contention and CPU scheduler queuing delays. io_uring maintains a flat, deterministic tail latency distribution because ring operations remain completely non-blocking.

### 2.2 Architectural Design

io_uring replaces synchronous system calls with two circular ring buffers mapped in shared memory:

- **Submission Queue (SQ):** User space enqueues I/O requests without entering the kernel
- **Completion Queue (CQ):** The kernel posts completed event notifications directly to shared memory

```
┌─────────────────────────────────────────────────────────────┐
│                    io_uring Architecture                     │
├─────────────────────────────────────────────────────────────┤
│                                                              │
│   Userspace                        Kernel                    │
│   ┌─────────────────┐             ┌─────────────────┐       │
│   │ Submission Queue│────────────▶│ SQ Poll Thread  │       │
│   │     (SQ)        │             │  (optional)     │       │
│   └─────────────────┘             └────────┬────────┘       │
│                                            │                 │
│                                            ▼                 │
│                                   ┌─────────────────┐       │
│                                   │  Async Engine   │       │
│                                   │  (non-blocking) │       │
│                                   └────────┬────────┘       │
│                                            │                 │
│                                            ▼                 │
│   ┌─────────────────┐             ┌─────────────────┐       │
│   │ Completion Queue│◀────────────│  CQ Notifier    │       │
│   │     (CQ)        │             │                 │       │
│   └─────────────────┘             └─────────────────┘       │
│                                                              │
└─────────────────────────────────────────────────────────────┘
```

### 2.3 Feature Enumeration

#### 2.3.1 Multishot Accept with IORING_FILE_INDEX_ALLOC

**Problem with traditional accept:** Each `accept()` syscall requires:
1. A system call entry
2. File descriptor table lock acquisition
3. File descriptor allocation
4. File structure allocation
5. Return to userspace

**Multishot accept solution:** A single SQE (Submission Queue Entry) with `IOSQE_IO_LINK` generates multiple CQEs (Completion Queue Entries) — one for each accepted connection — without re-submitting.

```c
// Traditional: 1 syscall per connection
for each connection:
    fd = accept(listen_fd, ...)  // Syscall #N

// io_uring multishot: 1 syscall total
sqe = io_uring_get_sqe(ring);
io_uring_prep_accept(sqe, listen_fd, addr, addrlen, 0);
sqe->flags |= IOSQE_IO_LINK;
sqe->flags |= IOSQE_MULTISHOT;  // Kernel 6.7+
// Returns CQEs for each connection until cancelled
```

**Fixed files optimization:** Pre-register a table of file descriptors with `IORING_REGISTER_FILES`:
- Eliminates per-operation fd table lookup
- Kernel uses direct array index instead of fd number
- Combined with `IORING_FILE_INDEX_ALLOC` for automatic allocation

```c
// Register fixed file table
io_uring_register_files(ring, fd_array, NR_FILES);

// Accept directly into fixed file slot
sqe->file_index = IORING_FILE_INDEX_ALLOC;  // Kernel picks slot
```

#### 2.3.2 Provided Buffer Rings

**Problem with traditional recv:** Each `recv()` requires the kernel to:
1. Allocate `sk_buff` in kernel space
2. Copy data to userspace buffer
3. Free `sk_buff`

**Provided buffer rings solution:** Userspace pre-registers a pool of buffers. The kernel writes directly to them.

```c
struct io_uring_buf_ring *br;
void *buffer_pool;

// Allocate and register buffer ring
br = io_uring_setup_buf_ring(ring, NR_BUFS, BGID, 0, &buffer_pool);

// Kernel fills buffers directly, posts CQEs with buffer IDs
// No copy, no sk_buff allocation for data
```

**Impact:** Eliminates one memory copy per packet, reduces kernel memory pressure.

#### 2.3.3 SEND_ZC (Zero-Copy Send)

**Problem with traditional send:** For large payloads (e.g., file downloads):
1. Copy data from page cache to userspace
2. Copy from userspace to kernel socket buffer
3. Copy from socket buffer to NIC DMA

**SEND_ZC solution:** Data goes from page cache directly to NIC.

```c
// Zero-copy send threshold (kernel 6.10+)
// Crossover point: ~3000 bytes for zerocopy being faster
sqe = io_uring_get_sqe(ring);
io_uring_prep_send_zc(sqe, fd, buf, len, MSG_ZEROCOPY, 0);
```

**From kernel 6.10 release notes:**
> "In local testing, the crossover point for send zerocopy being faster is now around 3000 byte packets, and it performs better than the sync syscall variants as well."

#### 2.3.4 RECVSEND_BUNDLE

**Problem with request-response patterns:** A typical HTTP request-response requires:
1. `recv()` syscall to read request
2. Process request
3. `send()` syscall to write response

That's 2+ syscalls per request minimum.

**RECVSEND_BUNDLE solution:** Bundle recv+send into a single SQE chain.

```c
// Bundle recv + send for request-response pattern
sqe_recv = io_uring_get_sqe(ring);
io_uring_prep_recv(sqe_recv, fd, req_buf, req_len, 0);
sqe_recv->flags |= IOSQE_IO_LINK;  // Link to next

sqe_send = io_uring_get_sqe(ring);
io_uring_prep_send(sqe_send, fd, resp_buf, resp_len, 0);

// Both execute in one kernel entry
```

#### 2.3.5 Tick-Coalesced Submit

**Problem with high-frequency submissions:** Under load, submitting after every operation creates syscall storms.

**Tick-coalesced solution:** Batch submissions within a reactor tick.

```c
#define MAX_SUBMIT_PER_TICK 32
#define MAX_COMPLETE_PER_TICK 64

void reactor_tick(struct io_uring *ring) {
    // 1. Process completions from previous tick
    unsigned head, count = 0;
    io_uring_for_each_cqe(ring, head, cqe) {
        process_completion(cqe);
        count++;
        if (count >= MAX_COMPLETE_PER_TICK) break;
    }
    io_uring_cq_advance(ring, count);
    
    // 2. Submit batched requests
    int submitted = io_uring_submit_and_wait_timeout(
        ring, 
        MAX_SUBMIT_PER_TICK,
        &timeout  // e.g., 1ms budget
    );
    
    // Prevents busy sockets from starving timers
}
```

**Sites/Enberg mandate:** Bounded per-reactor-tick submission prevents busy sockets from starving timer callbacks.

### 2.4 SQPOLL Mode (Zero-Syscall Submissions)

**`IORING_SETUP_SQPOLL`:** A dedicated kernel thread polls the SQ ring.

```c
struct io_uring_params params = {
    .flags = IORING_SETUP_SQPOLL,
    .sq_thread_idle = 2000,  // ms before kernel thread sleeps
    .sq_thread_cpu = 0,      // Pin to CPU 0
};
io_uring_queue_init_params(ENTRIES, ring, &params);
```

**Impact:** Zero syscalls for submission. The kernel thread polls the SQ, userspace just writes to shared memory.

**Caveat:** Requires `CAP_SYS_NICE` or `RLIMIT_RTTIME` for privileged operation, otherwise falls back to non-SQPOLL mode.

### 2.5 Driver Selection Logic

```mojo
struct IoUringProbe:
    kernel_version: Version
    features: Set[IoUringFeature]
    caps: Set[Capability]
    
    fn probe() -> Result[IoUringProbe, ProbeError]:
        probe = IoUringProbe()
        
        // Check kernel version (minimum 5.1 for basic, 5.19 for full features)
        probe.kernel_version = get_kernel_version()
        if probe.kernel_version < Version(5, 1, 0):
            return Error.KernelTooOld
            
        // Check for io_uring support
        ring = io_uring_setup(1, null)
        if ring < 0:
            return Error.IoUringNotAvailable
            
        // Probe features
        probe.features = Set()
        if io_uring_register_buffers_supported():
            probe.features.add(REGISTERED_BUFFERS)
        if io_uring_sqpoll_supported():
            probe.features.add(SQPOLL)
        if io_uring_multishot_accept_supported():
            probe.features.add(MULTISHOT_ACCEPT)
        if io_uring_send_zc_supported():
            probe.features.add(SEND_ZC)
            
        // Check capabilities
        probe.caps = Set()
        if has_cap(CAP_SYS_NICE):
            probe.caps.add(CAP_SYS_NICE)
        if has_cap(CAP_BPF):
            probe.caps.add(CAP_BPF)
            
        return Ok(probe)
    
    fn select_configuration(self) -> IoUringConfig:
        config = IoUringConfig.default()
        
        // Always-on features
        config.use_registered_buffers = true
        config.use_provided_buffers = true
        
        // Conditional features
        if SQPOLL in self.features and CAP_SYS_NICE in self.caps:
            config.use_sqpoll = true
            config.sq_thread_cpu = get_isolated_cpu()  // Prefer isolated CPU
            
        if MULTISHOT_ACCEPT in self.features:
            config.use_multishot_accept = true
            
        if SEND_ZC in self.features:
            config.send_zc_threshold = 3000  // bytes
            
        return config
```

---

## 3. Sans-I/O Protocol Cores

### 3.1 The Architectural Unlock

A sans-I/O protocol implementation is defined entirely in terms of synchronous functions returning synchronous results, and does not block or wait for any form of I/O.

**Core pattern:**
```python
# Sans-I/O protocol core
class ProtocolCore:
    def receive_bytes(self, data: bytes) -> list[Event]:
        """Feed bytes, get events. Pure function."""
        ...
    
    def send_event(self, event: Event) -> bytes:
        """Queue an event, get bytes to send. Pure function."""
        ...
    
    def next_deadline(self) -> float | None:
        """When does the protocol next need attention? None = never."""
        ...
```

**Key insight from Brett Cannon's sans-I/O guide:**

> "Such a protocol implementation is, at the surface level, not very useful. After all, it's not very helpful to write a network protocol implementation that doesn't speak to the network! However, it turns out that writing protocol implementations in this manner provides a number of extremely useful benefits."

### 3.2 Benefits for Sweet

1. **Testability:** Tests just shove sequences of bytes in and validate sequences of bytes out. No I/O mocking, no flaky tests.

2. **Driver Independence:** epoll, io_uring, AF_XDP are all just different ways to deliver bytes to the same state machine.

3. **100% Branch Coverage:** Because there are far fewer possible flows of control, it's much easier to hit complete test coverage.

4. **Cross-Platform:** The same protocol implementation works on any I/O model — asyncio, trio, io_uring, libuv.

### 3.3 Protocol Stack Architecture

```
┌─────────────────────────────────────────────────────────────┐
│                   Sans-I/O Protocol Stack                   │
├─────────────────────────────────────────────────────────────┤
│                                                              │
│   ┌─────────────────────────────────────────────────────┐   │
│   │              Application Layer (User Code)           │   │
│   └─────────────────────────────────────────────────────┘   │
│                           │                                  │
│                           ▼                                  │
│   ┌─────────────────────────────────────────────────────┐   │
│   │           HTTP/1.1 Parser (h11/hyper-h2 style)       │   │
│   │                                                       │   │
│   │   events: RequestReceived, Data, ResponseSent, ...   │   │
│   │   bytes_out = core.receive_bytes(bytes_in)           │   │
│   └─────────────────────────────────────────────────────┘   │
│                           │                                  │
│                           ▼                                  │
│   ┌─────────────────────────────────────────────────────┐   │
│   │                TLS 1.3 Core (shin style)             │   │
│   │                                                       │   │
│   │   events: HandshakeComplete, Decrypted, Alert, ...   │   │
│   │   plaintext = tls.step(ciphertext, eof=False)        │   │
│   └─────────────────────────────────────────────────────┘   │
│                           │                                  │
│                           ▼                                  │
│   ┌─────────────────────────────────────────────────────┐   │
│   │              TCP State Machine (if needed)           │   │
│   │                                                       │   │
│   │   events: Connected, Data, Closed, ...               │   │
│   └─────────────────────────────────────────────────────┘   │
│                           │                                  │
│                           ▼                                  │
│   ┌─────────────────────────────────────────────────────┐   │
│   │                    Driver Layer                       │   │
│   │                                                       │   │
│   │   epoll  │  io_uring  │  AF_XDP  │  (mock for tests) │   │
│   │                                                       │   │
│   │   All implement: submit_recv(), complete_batch()     │   │
│   └─────────────────────────────────────────────────────┘   │
│                                                              │
└─────────────────────────────────────────────────────────────┘
```

### 3.4 HTTP/2 State Machine Example

From hyper-h2's architecture:

> "h2 is fundamentally built on top of a pair of interacting Finite State Machines. One of these FSMs manages per-connection state, and another manages per-stream state."

```python
class H2Connection:
    """
    Sans-I/O HTTP/2 connection state machine.
    
    Usage:
        conn = H2Connection(config)
        events = conn.receive_data(network_bytes)
        for event in events:
            if isinstance(event, RequestReceived):
                response = handle_request(event)
                conn.send_headers(response.headers)
                conn.send_data(response.body)
        data_to_send = conn.data_to_send()
    """
    
    def __init__(self, config: H2Configuration):
        self._state_machine = H2StateMachine()
        self._inbound_buffer = bytearray()
        self._outbound_buffer = bytearray()
        
    def receive_data(self, data: bytes) -> list[Event]:
        """Process incoming bytes, return events."""
        self._inbound_buffer.extend(data)
        events = []
        
        while self._can_parse_frame():
            frame = self._parse_frame()
            frame_events = self._state_machine.process_frame(frame)
            events.extend(frame_events)
            
        return events
    
    def data_to_send(self) -> bytes:
        """Get bytes that need to be sent on the wire."""
        data = bytes(self._outbound_buffer)
        self._outbound_buffer.clear()
        return data
    
    # Pure state transitions, no I/O
    def send_headers(self, stream_id: int, headers: list[tuple[str, str]]):
        frame = self._state_machine.create_headers_frame(stream_id, headers)
        self._outbound_buffer.extend(frame.serialize())
    
    def send_data(self, stream_id: int, data: bytes):
        for chunk in self._chunk_data(data):
            frame = self._state_machine.create_data_frame(stream_id, chunk)
            self._outbound_buffer.extend(frame.serialize())
```

### 3.5 Testing Sans-I/O Cores

```python
def test_http_request_response():
    """Property: request-response roundtrip works for all valid HTTP/1.1 messages."""
    core = HTTP11Core()
    
    # Simulate receiving a request
    request_bytes = b"GET / HTTP/1.1\r\nHost: example.com\r\n\r\n"
    events = core.receive_bytes(request_bytes)
    
    assert len(events) == 1
    assert isinstance(events[0], RequestReceived)
    assert events[0].method == "GET"
    assert events[0].path == "/"
    
    # Simulate sending a response
    core.send_response(Response(status=200, body=b"Hello"))
    response_bytes = core.bytes_to_send()
    
    assert b"HTTP/1.1 200 OK" in response_bytes
    assert b"Hello" in response_bytes
    
    # No network, no sockets, no mocks — pure byte-level testing
```

**Differential fuzzing across drivers:**

```python
def test_driver_equivalence():
    """Invariant: all drivers deliver identical byte streams to the sans-I/O core."""
    test_cases = load_fuzz_corpus()  # 10M+ inputs per L12 posture
    
    for case in test_cases:
        epoll_result = run_with_driver(EpollDriver(), case)
        io_uring_result = run_with_driver(IoUringDriver(), case)
        af_xdp_result = run_with_driver(AfXdpDriver(), case)
        
        # Byte-stream equivalence
        assert epoll_result == io_uring_result == af_xdp_result
```

---

## 4. eBPF Socket Steering

### 4.1 The Problem: 4-Tuple Hash Breaks Under QUIC Migration

**TCP model:** A connection is identified by 4-tuple:
$$\text{Session} = \langle IP_{src}, Port_{src}, IP_{dst}, Port_{dst} \rangle$$

When using `SO_REUSEPORT`, the kernel hashes this 4-tuple to select which socket (worker) receives the packet. As long as the 4-tuple stays fixed, every packet lands on the same worker.

**QUIC model:** A connection is identified by Connection ID (CID), not 4-tuple:
$$\text{Session} = \langle CID \rangle$$

When a mobile client switches from Wi-Fi to 5G:
1. Source IP changes
2. Source port may change (NAT rebinding)
3. 4-tuple hash changes
4. Kernel routes packet to different worker
5. That worker has no TLS keys, no session state → packet dropped

**Result:** QUIC's headline feature (connection migration) is neutralized by a load-balancing mechanism that predates it.

### 4.2 The Solution: BPF_PROG_TYPE_SK_REUSEPORT

From Linux 4.19, you can attach a custom eBPF program to a reuseport group and let it make the socket-selection decision instead of the default hash.

```c
// eBPF program for QUIC CID-based steering
SEC("sk_reuseport")
int quic_cid_steering(struct sk_reuseport_md *ctx) {
    void *data = ctx->data;
    void *data_end = ctx->data_end;
    
    // Parse QUIC header
    struct quic_long_header *hdr = data;
    if ((void *)(hdr + 1) > data_end)
        return SK_PASS;  // Fallback to hash
    
    // Check if long header (handshake) or short header (1-RTT)
    if (hdr->type & 0x80) {
        // Long header: extract Destination CID
        __u8 cid_len = hdr->dest_cid_len;
        __u8 *cid = hdr->dest_cid;
        
        // First byte of CID encodes worker ID (per QUIC-LB convention)
        __u32 worker_id = cid[1];  // Second octet = server ID
        
        // Select socket from map
        return bpf_sk_select_reuseport(ctx, &socket_map, &worker_id, 0);
    } else {
        // Short header: first byte is worker ID
        __u32 worker_id = data[0];
        return bpf_sk_select_reuseport(ctx, &socket_map, &worker_id, 0);
    }
    
    return SK_PASS;  // Fallback to hash
}
```

### 4.3 Context Structure

```c
struct sk_reuseport_md {
    void *data;           // Start of packet data (TCP/UDP header)
    void *data_end;       // End of accessible data
    __u32 len;            // Total packet length
    __u32 eth_protocol;   // ETH_P_IP or ETH_P_IPV6
    __u32 ip_protocol;    // IPPROTO_TCP or IPPROTO_UDP
    __u32 bind_inany;     // Bound to INANY?
    __u32 hash;           // Hash of 4-tuple
    struct bpf_sock *sk;           // Selected socket
    struct bpf_sock *migrating_sk; // Socket being migrated (for migration events)
};
```

### 4.4 Socket Migration Support (Kernel 5.14+)

Before kernel 5.14, when a listener was closed:
- In-flight connections during 3-way handshake were dropped
- Child sockets in accept queue were dropped
- Even if other listeners could accept them

**Socket migration solution:**
```c
// Load with BPF_SK_REUSEPORT_SELECT_OR_MIGRATE attachment type
// Program is called for both initial selection and migration

SEC("sk_reuseport/migrate")
int quic_migration(struct sk_reuseport_md *ctx) {
    if (ctx->migrating_sk != NULL) {
        // This is a migration event
        // migrating_sk is the old socket being closed
        // Select new socket for in-flight connections
        
        __u32 new_worker = select_new_worker();
        return bpf_sk_select_reuseport(ctx, &socket_map, &new_worker, 0);
    } else {
        // Normal selection
        return quic_cid_steering(ctx);
    }
}
```

### 4.5 Production Implementation: Cloudflare's udpgrm

Cloudflare shipped `udpgrm` (UDP Graceful Restart Marshal) in May 2025:

**Key concepts:**
1. **Socket generation:** Set of reuseport-group sockets belonging to one deployment
2. **Working generation pointer:** Which generation receives new flows
3. **Flow dissector:** Decides if packet is new or established, routes accordingly
4. **SOCKHASH map:** Userspace daemon populates flow state

**Dissector modes:**
- `FLOW`: Fixed-size 4-tuple hash table (for protocols without connection identifiers)
- `CBPF`: Cookie-based routing (embedding routing info in packet, like QUIC CID)
- `NOOP`: Stateless protocols like DNS

### 4.6 Integration with Sweet

```mojo
struct EBPFSteeringConfig:
    enabled: Bool
    program_path: Path
    map_path: Path
    cap_bpf_present: Bool
    kernel_version: Version
    
    fn probe() -> Result[EBPFSteeringConfig, ProbeError]:
        config = EBPFSteeringConfig()
        
        // Check kernel version (minimum 4.19 for SK_REUSEPORT)
        config.kernel_version = get_kernel_version()
        if config.kernel_version < Version(4, 19, 0):
            return Error.KernelTooOld
            
        // Check CAP_BPF (or CAP_SYS_ADMIN for older kernels)
        config.cap_bpf_present = has_cap(CAP_BPF) or has_cap(CAP_SYS_ADMIN)
        if not config.cap_bpf_present:
            return Error.MissingCapability
            
        // Check if eBPF program can be loaded
        if not can_load_bpf_program("quic_steering.o"):
            return Error.BPFLoadFailed
            
        config.enabled = true
        return Ok(config)
```

---

## 5. Kernel TLS (kTLS)

### 5.1 Performance Case

From F5/NGINX testing (November 2021):

| Metric | Without kTLS | With kTLS | Improvement |
|--------|--------------|-----------|-------------|
| Throughput (FreeBSD 13.0) | 555 MB/s | 708 MB/s | **+28%** |
| Throughput (Ubuntu 21.10) | 654 MB/s | 741 MB/s | **+13%** |

**Key insight:** Data is encrypted directly in kernel space, before being passed to the network stack. This eliminates the need to copy data into user space to be encrypted by TLS libraries and then back into kernel space for transmission.

### 5.2 kTLS Modes

**1. Software Crypto Mode (TLS_SW):**
- Kernel handles encryption/decryption using host CPU
- Application performs TLS handshake, provides keys to kernel
- `write()` calls: application writes plaintext, kernel encrypts
- `read()` calls: kernel decrypts before giving to application

**2. Packet-based NIC Offload (TLS_HW):**
- NIC handles TLS encryption/decryption
- CPU never touches cryptographic operations
- Data arrives already decrypted
- Requires NIC with TLS offload support

**3. Full TCP NIC Offload (TLS_HW_RECORD):**
- NIC handles both TCP and TLS
- Maximum throughput
- Loses Linux networking features (iptables, traffic shaping)

### 5.3 Zero-Copy Operations

**Traditional TLS flow (1GB file upload):**
```
1. Encrypted data arrives at NIC
2. Kernel copies to socket buffers
3. Userspace reads encrypted data (copy)
4. CPU decrypts data
5. Userspace writes decrypted data (copy)
6. Kernel writes to disk

Total: 2+ memory copies, high CPU utilization, ~2GB data movement for 1GB file
```

**kTLS zero-copy flow:**
```
1. NIC decrypts data (hardware offload)
2. DMA directly to kernel memory
3. Application uses sendfile()/splice()
4. Kernel writes directly to disk

Total: Zero copies, minimal CPU, ~1GB data movement
```

### 5.4 Hardware Detection

```bash
# Check TLS offload features
ethtool -k eth0 | grep tls

# Expected output:
# tls-hw-tx-offload: on
# tls-hw-rx-offload: on
# tls-hw-record: off [fixed]
```

**Known TLS-capable hardware:**
- Intel X700 series (X710, X722) - i40e driver
- Intel E800 series (E810) - ice driver
- Mellanox/NVIDIA ConnectX-5, ConnectX-6 - mlx5_core driver
- Broadcom NetXtreme-E series - bnxt_en driver

### 5.5 Configuration

```mojo
struct KTLSConfig:
    enabled: Bool
    mode: KTLSMode  // SW, HW, HW_RECORD
    cipher_suites: Set[CipherSuite]
    nic_supports_offload: Bool
    
    fn probe() -> Result[KTLSConfig, ProbeError]:
        config = KTLSConfig()
        
        // Check kernel version (minimum 4.13 for basic, 4.17+ recommended)
        kernel = get_kernel_version()
        if kernel < Version(4, 13, 0):
            return Error.KernelTooOld
            
        // Check if TLS module is available
        if not module_loaded("tls"):
            if not can_load_module("tls"):
                return Error.TLSModuleUnavailable
                
        // Check hardware offload support
        config.nic_supports_offload = check_nic_tls_offload()
        
        // Select mode based on capabilities
        if config.nic_supports_offload:
            config.mode = KTLSMode.HW
        else:
            config.mode = KTLSMode.SW
            
        // Configure supported cipher suites
        config.cipher_suites = Set()
        config.cipher_suites.add(TLS_AES_128_GCM_SHA256)
        config.cipher_suites.add(TLS_AES_256_GCM_SHA384)
        
        // Gate on Wycheproof + constant-time audits (N1 posture)
        if not audit_passed("wycheproof") or not audit_passed("constant-time"):
            return Error.SecurityAuditFailed
            
        config.enabled = true
        return Ok(config)
```

### 5.6 Key Rotation Consideration

From the research: "kTLS's real cost is key rotation — renegotiate off-core and never hold a connection during rekey, or your failover story owns your latency story."

**Implementation:**
```mojo
struct KTLSKeyManager:
    current_key: TLSKey
    next_key: Optional[TLSKey]
    rotation_in_progress: Bool
    
    fn rotate_key(self, new_key: TLSKey):
        // Prepare new key off the critical path
        self.next_key = new_key
        
        // Schedule rotation for idle period
        self.rotation_in_progress = true
        
    fn complete_rotation(self):
        // Atomically swap keys
        // Never hold connection during rekey
        self.current_key = self.next_key
        self.next_key = None
        self.rotation_in_progress = false
```

---

## 6. AF_XDP (Tier-2, Flag-Gated)

### 6.1 What AF_XDP Provides

AF_XDP is a Linux socket interface for sending and receiving packets through XDP with low overhead. In zero-copy mode, packet buffers are shared between the application and the Ethernet driver, avoiding the normal socket-buffer copy in the data path.

**Key difference from DPDK:**
- DPDK: Takes NIC away from kernel entirely, requires hugepages, dedicated cores
- AF_XDP: Keeps stock kernel, works with standard NIC drivers, shares memory via UMEM

### 6.2 UMEM Architecture

The core engine of AF_XDP is UMEM — a contiguous region of virtual memory registered with the kernel. Memory is subdivided into fixed-size frames (typically 2048 or 4096 bytes).

**Four lockless SPSC ring queues:**

1. **Fill Ring** (Userspace → Kernel): Userspace places empty frame addresses for kernel to fill with incoming packets
2. **Rx Ring** (Kernel → Userspace): Kernel deposits filled frame descriptors
3. **Tx Ring** (Userspace → Kernel): Userspace queues frames for transmission
4. **Completion Ring** (Kernel → Userspace): Kernel returns transmitted frames for recycling

```
┌─────────────────────────────────────────────────────────────┐
│                      AF_XDP Architecture                     │
├─────────────────────────────────────────────────────────────┤
│                                                              │
│   Userspace                     Kernel                       │
│   ┌──────────────┐             ┌──────────────┐             │
│   │   Fill Ring  │────────────▶│   NIC Driver │             │
│   │   (empty)    │             │              │             │
│   └──────────────┘             │   DMA to     │             │
│                                │   UMEM       │             │
│   ┌──────────────┐             │              │             │
│   │   Rx Ring    │◀────────────│              │             │
│   │   (filled)   │             └──────────────┘             │
│   └──────────────┘                                          │
│                                                              │
│   ┌──────────────┐             ┌──────────────┐             │
│   │   Tx Ring    │────────────▶│   NIC Driver │             │
│   │   (to send)  │             │              │             │
│   └──────────────┘             │   DMA from   │             │
│                                │   UMEM       │             │
│   ┌──────────────┐             │              │             │
│   │ Completion   │◀────────────│              │             │
│   │ Ring         │             └──────────────┘             │
│   └──────────────┘                                          │
│                                                              │
│   ┌────────────────────────────────────────────┐            │
│   │                   UMEM                       │            │
│   │   [Frame 0][Frame 1][Frame 2]...[Frame N]   │            │
│   └────────────────────────────────────────────┘            │
│                                                              │
└─────────────────────────────────────────────────────────────┘
```

### 6.3 Performance Numbers

From RiceGuard production deployment:
- **24+ Mpps** per dual-socket node (vs ~1.5 Mpps for TUN)
- **< 1.2 microseconds** packet traversal latency
- **13 Mpps** achieved in Go on Intel ixgbe NIC (92% of 10G line rate)

### 6.4 eBPF Classifier

```c
// XDP program to redirect VPN traffic to AF_XDP socket
SEC("xdp")
int xdp_vpn_redirect(struct xdp_md *ctx) {
    void *data = (void *)(long)ctx->data;
    void *data_end = (void *)(long)ctx->data_end;
    
    // Parse Ethernet header
    struct ethhdr *eth = data;
    if ((void *)(eth + 1) > data_end)
        return XDP_PASS;
        
    // Only IPv4
    if (eth->h_proto != htons(ETH_P_IP))
        return XDP_PASS;
        
    // Parse IP header
    struct iphdr *ip = data + sizeof(*eth);
    if ((void *)(ip + 1) > data_end)
        return XDP_PASS;
        
    // Only UDP
    if (ip->protocol != IPPROTO_UDP)
        return XDP_PASS;
        
    // Parse UDP header
    struct udphdr *udp = (void *)ip + (ip->ihl * 4);
    if ((void *)(udp + 1) > data_end)
        return XDP_PASS;
        
    // Match VPN port (e.g., WireGuard 51820)
    if (udp->dest == htons(51820)) {
        // Redirect to AF_XDP socket for this queue
        return bpf_redirect_map(&xsk_map, ctx->rx_queue_index, XDP_PASS);
    }
    
    // Pass to normal kernel stack
    return XDP_PASS;
}
```

### 6.5 Go/No-Go Criteria for Tier-2

**Must beat io_uring driver by ≥ 15% at p99.9 on Profile C with ≤ 2× memory, else park.**

```mojo
struct AfXdpFeasibility:
    should_proceed: Bool
    throughput_improvement: Percent
    latency_p999_improvement: Percent
    memory_overhead: Factor
    operational_complexity: ComplexityScore
    
    fn evaluate() -> AfXdpFeasibility:
        result = AfXdpFeasibility()
        
        // Run benchmark on Profile C (mixed HTTP/1.1, H2, QUIC workload)
        io_uring_baseline = benchmark(IoUringDriver(), profile_c)
        af_xdp_result = benchmark(AfXdpDriver(), profile_c)
        
        result.throughput_improvement = 
            (af_xdp_result.throughput - io_uring_baseline.throughput) / 
            io_uring_baseline.throughput * 100
            
        result.latency_p999_improvement = 
            (io_uring_baseline.p999 - af_xdp_result.p999) / 
            io_uring_baseline.p999 * 100
            
        result.memory_overhead = 
            af_xdp_result.memory / io_uring_baseline.memory
            
        // Decision criteria
        result.should_proceed = 
            result.latency_p999_improvement >= 15 and
            result.memory_overhead <= 2.0
            
        return result
```

### 6.6 UMEM Sizing vs BlockPool Budget Law

From Sweet philosophy L5/L6:
> `live + promised + retiring <= usable`

**UMEM sizing:**
```mojo
struct UMEMConfig:
    num_frames: U64
    frame_size: U64
    total_size: U64
    
    fn calculate_from_blockpool(blockpool: BlockPool) -> UMEMConfig:
        config = UMEMConfig()
        config.frame_size = 2048  // Typical MTU + headroom
        
        // Must fit within BlockPool budget
        // live (in-use) + promised (fill ring) + retiring (completion ring) <= usable
        usable_frames = blockpool.usable // config.frame_size
        
        // Reserve space for fill and completion rings
        fill_ring_size = 4096
        completion_ring_size = 4096
        
        config.num_frames = usable_frames - fill_ring_size - completion_ring_size
        config.total_size = config.num_frames * config.frame_size
        
        return config
```

---

## 7. SO_TXTIME and EDT Pacing

### 7.1 The Problem: Egress Microbursts

When a VPN gateway or QUIC server flushes 32-64 packets in a single `sendmmsg()` loop:
- Packets hit the physical network queue within microseconds
- Instantaneous line rates spike to 100% capacity
- Intermediate switches exhaust shallow packet buffers
- Result: tail-drop packet loss, elevated jitter, bufferbloat

### 7.2 The Solution: Earliest Departure Time (EDT)

`SO_TXTIME` allows attaching explicit nanosecond departure timestamps to outgoing packets.

```c
// Enable SO_TXTIME
struct sock_txtime cfg = {
    .clockid = CLOCK_MONOTONIC,
    .flags = SOF_TXTIME_REPORT_ERRORS
};
setsockopt(fd, SOL_SOCKET, SO_TXTIME, &cfg, sizeof(cfg));

// Send packet with scheduled departure time
uint64_t txtime = get_monotonic_time() + delay_ns;
struct msghdr msg = {...};
struct cmsghdr *cmsg = CMSG_FIRSTHDR(&msg);
cmsg->cmsg_level = SOL_SOCKET;
cmsg->cmsg_type = SCM_TXTIME;
cmsg->cmsg_len = CMSG_LEN(sizeof(uint64_t));
memcpy(CMSG_DATA(cmsg), &txtime, sizeof(uint64_t));
sendmsg(fd, &msg, 0);
```

### 7.3 Pacing Calculation

$$\Delta t = \frac{\text{Packet Size (bits)}}{\text{Target Pacing Rate (bps)}}$$

For a 1500-byte packet at 1 Gbps target:
$$\Delta t = \frac{1500 \times 8}{10^9} = 12 \mu s$$

### 7.4 Performance Impact

From VPNRice benchmarks on 20,000 WireGuard tunnels:

| Metric | Unpaced | SO_TXTIME Paced | Improvement |
|--------|---------|-----------------|-------------|
| Instantaneous Peak Burst | 9.8 Gbps | 2.4 Gbps | **75.5% reduction** |
| Switch Packet Drops | 1.84% | 0.01% | **99.4% elimination** |
| Transit Buffer Delay | 38.4 ms | 2.1 ms | **18.2× lower** |
| VoIP/Video Jitter (P99) | 24.6 ms | 1.8 ms | **13.6× reduction** |
| Effective Goodput | 6.2 Gbps | 9.4 Gbps | **+51.6%** |
| CPU Utilization | 16.4% | 17.1% | Minimal overhead |

### 7.5 Hardware Offload

On systems with modern NICs (Intel E810, Mellanox ConnectX-6), the kernel offloads scheduled release directly to hardware transmit queues, freeing host CPU from software timer handling.

### 7.6 Deep Insight: Hardware Timer Resolution

> "Hardware timers under 100 µs resolution lie — they round, and rounding shows up as tail jitter you'll chase for weeks if you don't know pacing belongs in the qdisc."

The ETF (Earliest TxTime First) qdisc provides kernel-level scheduling:

```bash
# Configure ETF qdisc
tc qdisc add dev eth0 root handle 1: etf \
    clockid CLOCK_TAI \
    delta 50000 \  # 50us before transmission
    offload  # Hardware offload
```

---

## 8. UDP GRO/GSO for QUIC

### 8.1 The Problem: Per-Packet Overhead

QUIC runs over UDP, which means:
- Each QUIC packet becomes a UDP datagram
- Each datagram triggers interrupt handling
- High packet rates = high interrupt overhead

### 8.2 GSO (Generic Segmentation Offload)

GSO allows applications to pass a large buffer (up to 64 KB) to the kernel, which chops it into smaller packets:

```c
// Enable UDP GSO
int val = 1;
setsockopt(fd, SOL_UDP, UDP_SEGMENT, &val, sizeof(val));

// Send large buffer, kernel segments
struct iovec iov = {
    .iov_base = large_buffer,  // Up to 64KB
    .iov_len = 65536
};
struct msghdr msg = {
    .msg_iov = &iov,
    .msg_iovlen = 1
};

// gso_size is set via cmsg
struct cmsghdr *cmsg = CMSG_FIRSTHDR(&msg);
cmsg->cmsg_level = SOL_UDP;
cmsg->cmsg_type = UDP_SEGMENT;
cmsg->cmsg_len = CMSG_LEN(sizeof(uint16_t));
uint16_t gso_size = 1200;  // QUIC MTU
memcpy(CMSG_DATA(cmsg), &gso_size, sizeof(gso_size));

sendmsg(fd, &msg, 0);
```

**Requirements:**
- All packets go to the same destination
- All packets except the last have the same size

### 8.3 GRO (Generic Receive Offload)

GRO coalesces multiple incoming packets into a single larger segment before passing to the application:

```bash
# Enable GRO on interface
ethtool -K eth0 gro on
```

### 8.4 Impact for QUIC

From quic-go documentation:
> "Enabling GSO by default costs nothing in throughput but saves 1.6-1.7x CPU per byte."

From nginx QUIC optimization PR:
> "Enabling GSO by default costs nothing in throughput but saves 1.6-1.7x CPU per byte. Releasing buffer memory on free cuts peak per-connection memory by 38%."

---

## 9. Thread-Per-Core Architecture

### 9.1 The Architecture

Thread-per-core eliminates threads from the picture altogether:
- Each CPU core runs a single thread
- Threads are pinned to specific CPUs
- OS scheduler cannot move threads around
- No context switches between application threads
- No locks needed (each core owns its data exclusively)

### 9.2 Performance Impact

From Datadog's Glommio research:

> "Research recently demonstrated that a thread-per-core architecture can improve tail latencies of applications by up to 71%."

**Why it works:**
1. **No locks:** If there's a single thread of execution, two things can't happen at the same time
2. **No context switches:** Context switches cost ~5 microseconds — more than modern NVMe I/O
3. **Cache locality:** Data stays in the same CPU's cache

### 9.3 Apache Iggy's Migration Journey

Apache Iggy migrated from tokio (work-stealing executor) to thread-per-core with io_uring:

| Configuration | P999 Latency | P9999 Latency | Improvement |
|---------------|--------------|---------------|-------------|
| tokio (32 partitions) | 5.43 ms | 27.52 ms | baseline |
| thread-per-core (32 partitions) | 2.38 ms | 11.83 ms | **+56-57%** |
| tokio + fsync (16 partitions) | 21.52 ms | 23.15 ms | baseline |
| thread-per-core + fsync (16 partitions) | 16.27 ms | 18.98 ms | **+24%** |

**Key finding:** The more partitions and producers, the better thread-per-core performs.

### 9.4 Integration with io_uring

Glommio (Datadog's thread-per-core runtime) uses three io_uring instances per thread:

```
┌─────────────────────────────────────────────────────────────┐
│                Glommio Thread Architecture                   │
├─────────────────────────────────────────────────────────────┤
│                                                              │
│   Per-Thread io_uring Instances:                            │
│                                                              │
│   ┌─────────────────┐  ┌─────────────────┐                  │
│   │   Main Ring     │  │  Latency Ring   │                  │
│   │   (throughput)  │  │  (latency-crit) │                  │
│   └────────┬────────┘  └────────┬────────┘                  │
│            │                    │                            │
│            │   Poll on each     │                            │
│            │   other's fd       │                            │
│            │                    │                            │
│            └────────┬───────────┘                            │
│                     │                                        │
│                     ▼                                        │
│   ┌─────────────────────────────────────┐                   │
│   │        Poll Ring (NVMe)              │                   │
│   │   No interrupts, explicit polling    │                   │
│   └─────────────────────────────────────┘                   │
│                                                              │
└─────────────────────────────────────────────────────────────┘
```

**Latency-sensitive tasks:** Yield when events appear in the latency ring
**Throughput-oriented tasks:** Run for longer blocks of time

### 9.5 Sharding Strategy

For thread-per-core to work, requests must be consistently routed to the same core:

```mojo
struct ShardRouter:
    num_shards: U64
    
    fn route(self, key: RoutingKey) -> ShardId:
        // Hash-based routing
        hash = murmurhash3(key)
        return hash % self.num_shards
        
    fn route_connection(self, connection_id: ConnectionId) -> ShardId:
        // For QUIC, embed worker ID in Connection ID
        return connection_id.worker_id
```

---

## 10. Syscall Budget Metric

### 10.1 The Key Insight

> "Latency wins at the syscall boundary are limited by a number nobody benchmarks — syscalls per request. Measure that first and everything else follows."

### 10.2 Benchmark Results

From the research:

| Interface | Syscalls per Request | Context Switches/s |
|-----------|---------------------|-------------------|
| epoll (traditional) | 2-3 | 124,000/s |
| io_uring (batched) | 0.04 (under load) | 47,100/s |
| **Improvement** | **50-75× fewer** | **62% reduction** |

### 10.3 Per-Request Syscall Breakdown

**Traditional epoll HTTP request:**
```
1. accept()         - Acquire new connection
2. epoll_ctl()      - Add fd to epoll set
3. epoll_wait()     - Wait for readability
4. recv()           - Read request data
5. epoll_wait()     - Wait for writability
6. send()           - Send response
7. close()          - Close connection (or keep-alive)

Total: 6-7 syscalls per request (minimum)
```

**io_uring batched HTTP request:**
```
1. Submit batch (accept + recv + send linked) - 0 syscalls (SQPOLL)
2. Complete batch - 0 syscalls (poll CQ in shared memory)

Total: 0.04 syscalls per request (amortized over batch)
```

### 10.4 Measuring Syscall Budget

```mojo
struct SyscallBudget:
    syscalls_per_request: F64
    context_switches_per_sec: U64
    user_kernel_transitions: U64
    
    fn measure(driver: Driver, duration: Duration) -> SyscallBudget:
        // Use perf_events or eBPF to count syscalls
        start = get_syscall_count()
        requests = run_benchmark(driver, duration)
        end = get_syscall_count()
        
        return SyscallBudget(
            syscalls_per_request: (end.syscalls - start.syscalls) / requests,
            context_switches_per_sec: (end.csw - start.csw) / duration.seconds(),
            user_kernel_transitions: end.transitions - start.transitions
        )
```

### 10.5 Profile A-D Performance Targets

| Profile | Description | Target syscalls/req | Target p99.9 |
|---------|-------------|---------------------|--------------|
| A | HTTP/1.1 keep-alive, small bodies | < 2 | < 5 ms |
| B | HTTP/2 multiplexed, many streams | < 1 | < 3 ms |
| C | Mixed HTTP/1.1, H2, QUIC | < 0.5 | < 2 ms |
| D | TLS-heavy, large bodies | < 3 (with kTLS) | < 10 ms |

---

## 11. Driver Port Specification

### 11.1 Interface Definition

```mojo
// The driver port - all drivers must implement this interface
protocol DriverPort:
    // Lifecycle
    fn init(config: DriverConfig) -> Result[void, DriverError]
    fn probe() -> Result[ProbeResult, ProbeError]
    fn shutdown() -> void
    
    // Submission (non-blocking)
    fn submit_recv(self, conn: ConnectionId, buffer: BufferSlot) -> Result[void, DriverError]
    fn submit_send(self, conn: ConnectionId, buffer: BufferSlice) -> Result[void, DriverError]
    fn submit_accept(self, listener: ListenerId) -> Result[void, DriverError]
    fn submit_timer(self, deadline: Instant, token: TimerToken) -> Result[void, DriverError]
    
    // Completion (batch processing)
    fn complete_batch(self, budget: U32) -> Iterator[Completion]
    
    // Observability
    fn metrics(self) -> DriverMetrics
    
// Completion events
variant Completion:
    case RecvComplete(conn: ConnectionId, buffer: BufferSlice, bytes_read: U64)
    case SendComplete(conn: ConnectionId, buffer: BufferSlice)
    case AcceptComplete(listener: ListenerId, conn: ConnectionId, peer: SocketAddr)
    case TimerComplete(token: TimerToken)
    case Error(conn: ConnectionId, error: DriverError)
    
// Metrics for observability
struct DriverMetrics:
    syscalls_per_request: F64
    bytes_copied: U64
    zero_copy_hits: U64
    steering_migrations: U64
    probe_decisions: Map[String, Bool]
```

### 11.2 Memory Laws

```mojo
// All drivers must satisfy these memory invariants
struct DriverMemoryLaws:
    // Completions land in pre-registered pool slabs
    fn completion_buffer(self, completion: Completion) -> BufferSlot:
        // Must return a slot from the pre-registered pool
        // NEVER allocate on the completion path
        return self.pool.get_slot(completion.buffer_id)
        
    // Buffer pools are sized per L5/L6 budget law
    fn validate_pool_budget(self) -> Result[void, MemoryError]:
        live = self.pool.live_slots
        promised = self.pool.promised_slots
        retiring = self.pool.retiring_slots
        usable = self.pool.total_slots
        
        if live + promised + retiring > usable:
            return Error.BudgetExceeded
        return Ok()
```

### 11.3 Fail-Closed Probing

```mojo
// Probing must never silently continue with a half-initialized fast path
struct ProbeResult:
    driver_available: Bool
    features_enabled: Set[Feature]
    features_disabled: Map[Feature, String]  // Feature -> reason
    fallback_to: Optional[DriverType]
    
fn probe_all_drivers() -> DriverType:
    // Try drivers in order of preference
    for driver_type in [IoUring, KtlsAdapter, SteeringProbe, Epoll]:
        result = driver_type.probe()
        
        if result.driver_available:
            log_structured("driver_selected",
                driver=driver_type,
                features=result.features_enabled,
                disabled=result.features_disabled
            )
            return driver_type
            
        // Log why this driver wasn't selected
        log_structured("driver_probe_failed",
            driver=driver_type,
            reason=result.failure_reason,
            fallback=result.fallback_to
        )
        
    // Should never reach here (Epoll is always available)
    panic("No driver available")
```

---

## 12. Developer Experience for Framework Migrants

### 12.1 Target Audience Mapping

| Migrant from | What they expect | Sweet surface |
|--------------|------------------|---------------|
| Express/Fastify | `app.get(path, handler)`, middleware chain, JSON by default | Contract-first route syntax; middleware as typed layers; `Json[T]` extractors |
| FastAPI | Pydantic models, auto OpenAPI, DI via `Depends` | OpenAPI 3.1 from `CanonicalOpIR`; ports as explicit `Depends`-like narrow capabilities |
| Go net/http | Handler signature + context, stdlib batteries | Handler-as-extractor signatures; `Outcome[A,E]` replaces error returns; compile-time route-conflict failure |
| EffectTS users | `<A, E, R>` contracts | Direct adoption |

### 12.2 DX Rules

1. **No fast path may require user opt-in syntax:** Performance features are boot-level, probed, and default-on when safe. A user who writes only routes gets everything.

2. **Diagnostics, not configuration, is the escape hatch:** One declarative `drivers:` block in settings for benchmarks and debugging, with everything defaulting to `auto`. Document `auto` as the only supported production mode.

### 12.3 sweet doctor Output

```
$ sweet doctor

Sweet Framework v1.0.0
Kernel: Linux 6.8.0-generic
Architecture: x86_64 (8 cores, 2 NUMA nodes)

Driver Selection:
  ✓ io_uring selected (kernel 6.8+)
    • multishot accept: on
    • provided buffers: on (4096 slots × 2048 bytes)
    • SEND_ZC: on (threshold: 3000 bytes)
    • SQPOLL: off (CAP_SYS_NICE not available)
  ✓ kTLS: on (software mode)
    • NIC offload: not supported (Intel I225-V)
    • Cipher suites: TLS_AES_128_GCM_SHA256, TLS_AES_256_GCM_SHA384
  ⚠ eBPF steering: off (CAP_BPF absent)
    • QUIC connections will use hash-based routing
    • Migration may route to different workers
  ✗ AF_XDP: not probed (disabled by default)

Performance Profile:
  Syscalls/request: 0.12 (target: < 0.5) ✓
  p99 latency: 1.4ms (target: < 2ms) ✓
  Zero-copy hit rate: 67%

Recommendations:
  • Enable CAP_BPF for QUIC connection migration support
  • Consider NIC with TLS offload for improved kTLS performance
```

---

## 13. Implementation Roadmap

### Phase 1: Foundation (Tier-0)

1. **DriverPort Interface:** Define the protocol, implement for epoll
2. **Sans-I/O Protocol Cores:** HTTP/1.1 parser, TLS 1.3 core
3. **Arena Allocator:** Per-request memory management
4. **SPSC Ring Buffers:** Cross-core communication

### Phase 2: Performance (Tier-1)

1. **IoUringDriver:** Full implementation with all features
2. **KtlsAdapter:** kTLS integration with hardware detection
3. **SteeringProbe:** SO_REUSEPORT + eBPF for QUIC
4. **Benchmark Harness:** Profile A-D measurement

### Phase 3: Advanced (Tier-2)

1. **AfXdpDriver:** Flag-gated prototype for UDP/QUIC
2. **SO_TXTIME Integration:** EDT pacing for QUIC
3. **Differential Fuzzing:** Driver equivalence testing

---

## 14. Key References

### io_uring
- [io_uring vs epoll benchmarks](https://hackernoon.com/why-io_uring-crushes-epoll-in-tail-latency-empirical-linux-gateway-benchmarks) - 2.8x throughput, 78% lower p99.9
- [liburing wiki](https://github.com/axboe/liburing/wiki) - Official documentation
- [io_uring man pages](https://man7.org/linux/man-pages/man7/io_uring.7.html) - API reference

### Sans-I/O
- [How to Sans-I/O](https://github.com/brettcannon/sans-io/blob/main/how-to-sans-io.rst) - Brett Cannon's guide
- [hyper-h2](https://python-hyper.org/projects/hyper-h2/en/stable/) - HTTP/2 state machine
- [milli-http](https://github.com/computer-whisperer/milli-http) - Sans-I/O HTTP/1.1, H2, H3 + QUIC

### eBPF Steering
- [BPF_PROG_TYPE_SK_REUSEPORT](https://docs.ebpf.io/linux/program-type/BPF_PROG_TYPE_SK_REUSEPORT/) - eBPF docs
- [udpgrm](https://github.com/cloudflare/udpgrm) - Cloudflare's graceful restart marshal
- [QUIC-LB draft](https://www.ietf.org/archive/id/draft-ietf-quic-load-balancers-22.html) - CID encoding convention

### kTLS
- [NGINX kTLS blog](https://www.f5.com/company/blog/nginx/improving-nginx-performance-with-kernel-tls.html) - Setup and performance
- [NVIDIA TLS Offload](https://docs.nvidia.com/doca/archive/2-9-5/kernel-transport-layer-security-ktls-offloads) - Hardware offload guide
- [kTLS kernel docs](https://www.kernel.org/doc/html/latest/networking/tls.html) - Kernel documentation

### AF_XDP
- [AF_XDP tutorial](https://github.com/xdp-project/xdp-tutorial/blob/master/advanced03-AF_XDP/README.org) - XDP project
- [AF_XDP performance](https://vpnrice.com/news/linux-af-xdp-xsk-umem-zero-copy-vpn-datapath) - 24 Mpps benchmarks

### Thread-Per-Core
- [Glommio](https://github.com/DataDog/glommio) - Datadog's thread-per-core runtime
- [Apache Iggy migration](https://iggy.apache.org/blogs/2026/02/27/thread-per-core-io_uring/) - Tokio to thread-per-core

---

## 15. For the Chosen Ones

The insights separating people who've shipped low-latency systems from those who've read about them:

1. **Syscalls per request is the metric nobody benchmarks.** Measure that first and everything else follows.

2. **Kernel bypass mostly buys you determinism, not mean speed.** You remove the scheduler, softirq, and cross-core migration variance that dominates p99.999 — which is why quant shops pay for DPDK and why a general web framework should take the determinism it can get (core pinning, `DEFER_TASKRUN`, steering) and stop before the operations burden of bypass.

3. **The quiet superpower of sans-I/O cores is that drivers become cheap to test.** Property tests can replay identical byte streams through epoll and io_uring drivers and diff the state-machine traces, catching driver bugs that latency benchmarks never isolate.

4. **`SO_TXTIME`/EDT pacing beats busy pacing loops because hardware timers under 100 µs resolution lie.** They round, and rounding shows up as tail jitter you'll chase for weeks if you don't know pacing belongs in the qdisc.

5. **kTLS's real cost is key rotation.** Renegotiate off-core and never hold a connection during rekey, or your failover story owns your latency story.

6. **The deepest insight: the fastest path through the kernel is the one you never enter.** Most "fast framework" wins at scale come from doing fewer syscalls, fewer copies, and fewer allocations per request than the framework you replaced — which is arithmetic, not heroics. Sweet's L7/L8 laws already encode this; the driver program is just their kernel-side enforcement.

7. **The real goal is narrower than "custom drivers for extreme speeds":** A capability ladder of kernel/network drivers that the runtime probes at boot, selects silently, and degrades gracefully from — so a user migrating from Express, Fastify, FastAPI, or Go writes normal handlers and gets io_uring, kernel TLS, and eBPF steering for free, and never learns what any of those are.
