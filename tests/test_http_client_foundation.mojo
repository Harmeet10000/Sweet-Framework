# Test for Task 1: HTTP Client Foundation
# Tests subtasks 1.1 and 1.2

from sweet.client.pool import HostPort, Connection, HostPool, ConnectionPool, ConnectionMetrics
from sweet.client.config import PoolConfig
from sweet.client.client import ClientRequest, ClientResponse
from sweet.core.error import Error


# Mojo 1.2 removed the old testing assert module; local equivalents keep the
# original test bodies unchanged.
def assert_equal[T: Equatable & Writable](actual: T, expected: T) raises Error:
    if not (actual == expected):
        raise Error("assert_equal failed")


def assert_not_equal[T: Equatable & Writable](actual: T, expected: T) raises Error:
    if actual == expected:
        raise Error("assert_not_equal failed")


def assert_true(condition: Bool, message: String = "assert_true failed") raises Error:
    if not condition:
        raise Error(message)


def assert_false(condition: Bool, message: String = "assert_false failed") raises Error:
    if condition:
        raise Error(message)


def test_host_port_creation() raises Error:
    """Test HostPort creation and key generation."""
    var hp = HostPort("example.com", 80)
    assert_equal(hp.host, "example.com")
    assert_equal(hp.port, 80)
    assert_equal(hp.key(), "example.com:80")
    print("✓ HostPort creation and key generation works")


def test_connection_creation() raises Error:
    """Test Connection creation and lifecycle tracking."""
    var target = HostPort("example.com", 443)
    var conn = Connection(1, target, "HTTP/1.1", 0)
    
    assert_equal(conn.id, 1)
    assert_equal(conn.protocol, "HTTP/1.1")
    assert_equal(conn.is_active, False)
    assert_equal(conn.is_healthy, True)
    assert_equal(conn.request_count, 0)
    
    # Test marking active
    conn.mark_active()
    assert_equal(conn.is_active, True)
    assert_equal(conn.request_count, 1)
    
    # Test marking idle
    conn.mark_idle(100)
    assert_equal(conn.is_active, False)
    assert_equal(conn.last_used_at_ms, 100)
    
    # Test idle expiration
    assert_equal(conn.is_idle_expired(100, 30000), False)
    assert_equal(conn.is_idle_expired(30100, 30000), False)
    assert_equal(conn.is_idle_expired(30101, 30000), True)
    
    print("✓ Connection creation and lifecycle tracking works")


def test_request_builder_pattern() raises Error:
    """Test ClientRequest builder pattern."""
    var req = ClientRequest("GET", "http://example.com/api")
    req.with_header("Authorization", "Bearer token123")
    req.with_header("Content-Type", "application/json")
    req.with_body('{"test": true}')
    req.with_timeout(10000)
    req.with_metadata("request_id", "req-123")
    
    assert_equal(req.method, "GET")
    assert_equal(req.url, "http://example.com/api")
    assert_equal(req.body, '{"test": true}')
    assert_equal(req.timeout_ms, 10000)
    assert_true("Authorization" in req.headers)
    assert_true("request_id" in req.metadata)
    
    print("✓ Request builder pattern works")


def test_response_status_helpers() raises Error:
    """Test ClientResponse status helper methods."""
    var success = ClientResponse(200)
    assert_true(success.is_success())
    assert_false(success.is_redirect())
    assert_false(success.is_error())
    
    var redirect = ClientResponse(301)
    assert_false(redirect.is_success())
    assert_true(redirect.is_redirect())
    assert_false(redirect.is_error())
    
    var client_error = ClientResponse(404)
    assert_false(client_error.is_success())
    assert_false(client_error.is_redirect())
    assert_true(client_error.is_error())
    
    var server_error = ClientResponse(500)
    assert_false(server_error.is_success())
    assert_false(server_error.is_redirect())
    assert_true(server_error.is_error())
    
    print("✓ Response status helper methods work")


def test_host_pool_isolation() raises Error:
    """Test per-host connection pool isolation (Requirement 1.1)."""
    var target1 = HostPort("example.com", 80)
    var target2 = HostPort("example.com", 443)
    var pool1 = HostPool(target1, 8, 64)
    var pool2 = HostPool(target2, 8, 64)
    
    assert_equal(pool1.target.key(), "example.com:80")
    assert_equal(pool2.target.key(), "example.com:443")
    assert_not_equal(pool1.target.key(), pool2.target.key())
    
    print("✓ Host pool isolation works (Requirement 1.1)")


def test_connection_pool_acquire_and_reuse() raises Error:
    """Test connection pool acquisition and reuse (Requirements 1.2, 1.7)."""
    var config = PoolConfig(8, 30000, 64, 5000)
    var pool = ConnectionPool(config)
    
    # Acquire first connection
    try:
        var conn1 = pool.acquire("example.com", 80, "HTTP/1.1", 0, 1)
        assert_equal(conn1.target.host, "example.com")
        assert_equal(conn1.target.port, 80)
        assert_equal(pool.stats().created, 1)
        assert_equal(pool.stats().reused, 0)
        
        # Release connection
        pool.release(conn1, 100)
        
        # Acquire again - should reuse
        var conn2 = pool.acquire("example.com", 80, "HTTP/1.1", 200, 1)
        assert_equal(conn2.id, conn1.id)  # Same connection ID
        assert_equal(pool.stats().created, 1)  # Still only 1 created
        assert_equal(pool.stats().reused, 1)  # 1 reused
        
        print("✓ Connection pool acquire and reuse works (Requirements 1.2, 1.7)")
    except e:
        print("✗ Connection pool test failed: " + e.message)
        raise e^


def test_connection_pool_max_size_enforcement() raises Error:
    """Test connection pool max size enforcement (Requirements 1.3, 1.4)."""
    var config = PoolConfig(2, 30000, 1, 5000)  # Max 2 connections, max 1 pending
    var pool = ConnectionPool(config)
    
    try:
        # Acquire first two connections - should succeed
        var conn1 = pool.acquire("example.com", 80, "HTTP/1.1", 0, 1)
        var conn2 = pool.acquire("example.com", 80, "HTTP/1.1", 0, 1)
        assert_equal(pool.stats().created, 2)
        
        # Try to acquire third - should fail (queue exhausted)
        var failed = False
        try:
            var conn3 = pool.acquire("example.com", 80, "HTTP/1.1", 0, 1)
        except:
            failed = True
        
        assert_true(failed)
        assert_equal(pool.stats().errors, 1)
        
        print("✓ Connection pool max size enforcement works (Requirements 1.3, 1.4)")
    except e:
        print("✗ Max size test failed: " + e.message)
        raise e^


def test_idle_connection_cleanup() raises Error:
    """Test idle connection cleanup (Requirement 1.5)."""
    var config = PoolConfig(8, 30000, 64, 5000)  # 30 second idle timeout
    var pool = ConnectionPool(config)
    
    try:
        # Create and release a connection
        var conn = pool.acquire("example.com", 80, "HTTP/1.1", 0, 1)
        pool.release(conn, 100)
        
        # Cleanup before timeout - should not remove
        var removed1 = pool.cleanup_idle(15000)
        assert_equal(removed1, 0)
        
        # Cleanup after timeout - should remove
        var removed2 = pool.cleanup_idle(30101)
        assert_equal(removed2, 1)
        assert_equal(pool.stats().closed, 1)
        
        print("✓ Idle connection cleanup works (Requirement 1.5)")
    except e:
        print("✗ Idle cleanup test failed: " + e.message)
        raise e^


def test_error_connection_removal() raises Error:
    """Test error-based connection removal (Requirement 1.6)."""
    var config = PoolConfig(8, 30000, 64, 5000)
    var pool = ConnectionPool(config)
    
    try:
        # Create a connection
        var conn = pool.acquire("example.com", 80, "HTTP/1.1", 0, 1)
        conn.mark_failed()
        
        # Remove the failed connection
        pool.remove(conn)
        assert_equal(pool.stats().closed, 1)
        
        print("✓ Error connection removal works (Requirement 1.6)")
    except e:
        print("✗ Error removal test failed: " + e.message)
        raise e^


def test_connection_pool_shutdown() raises Error:
    """Test graceful connection pool shutdown."""
    var config = PoolConfig(8, 30000, 64, 5000)
    var pool = ConnectionPool(config)
    
    try:
        # Create and release some connections
        var conn1 = pool.acquire("example.com", 80, "HTTP/1.1", 0, 1)
        var conn2 = pool.acquire("example.com", 443, "HTTP/1.1", 0, 1)
        pool.release(conn1, 100)
        # conn2 stays active
        
        # Shutdown should close all connections
        pool.shutdown()
        assert_equal(len(pool.pools), 0)
        
        print("✓ Connection pool shutdown works")
    except e:
        print("✗ Shutdown test failed: " + e.message)
        raise e^


def test_metrics_tracking() raises Error:
    """Test connection metrics tracking (Requirement 1.7)."""
    var config = PoolConfig(8, 30000, 64, 5000)
    var pool = ConnectionPool(config)
    
    try:
        # Track created
        var conn1 = pool.acquire("example.com", 80, "HTTP/1.1", 0, 1)
        assert_equal(pool.stats().created, 1)
        
        # Track reused
        pool.release(conn1, 100)
        var conn2 = pool.acquire("example.com", 80, "HTTP/1.1", 200, 1)
        assert_equal(pool.stats().reused, 1)
        
        # Track closed
        pool.remove(conn2)
        assert_equal(pool.stats().closed, 1)
        
        # Track errors
        try:
            var config_small = PoolConfig(1, 30000, 1, 5000)
            var pool_small = ConnectionPool(config_small)
            var c1 = pool_small.acquire("test.com", 80, "HTTP/1.1", 0, 1)
            var c2 = pool_small.acquire("test.com", 80, "HTTP/1.1", 0, 1)
        except:
            pass
        
        print("✓ Metrics tracking works (Requirement 1.7)")
    except e:
        print("✗ Metrics test failed: " + e.message)
        raise e^


def run_all_tests() raises Error:
    print("\n=== Testing HTTP Client Foundation (Task 1) ===\n")
    
    # Subtask 1.1: Core data models
    print("-- Subtask 1.1: Core Data Models --")
    test_host_port_creation()
    test_connection_creation()
    test_request_builder_pattern()
    test_response_status_helpers()
    
    # Subtask 1.2: ConnectionPool with per-host isolation
    print("\n-- Subtask 1.2: ConnectionPool with Per-Host Isolation --")
    test_host_pool_isolation()
    test_connection_pool_acquire_and_reuse()
    test_connection_pool_max_size_enforcement()
    test_idle_connection_cleanup()
    test_error_connection_removal()
    test_connection_pool_shutdown()
    test_metrics_tracking()
    
    print("\n=== All Tests Passed! ===\n")


def main() raises:
    # Mojo 1.2: main() may only raise the builtin Error, so the sweet
    # Error raised by the framework is converted to its message here.
    try:
        run_all_tests()
    except e:
        raise String(e)
