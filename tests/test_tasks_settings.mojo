from std.testing import assert_equal, assert_true
from sweet.tasks.local import TaskQueue
from sweet.tasks.queue import LocalReceipt, CommittedReceipt
from sweet.tasks.executor import ClockSample as TestClock
from sweet.config.server import Setting, SettingsSnapshot


def main() raises:
    var q = TaskQueue(1)
    var data: List[UInt8] = [65]
    var local: LocalReceipt = q.enqueue(data, 115)
    data[0] = 66
    expect_empty(q, 99)
    try:
        _ = q.enqueue(data, 120)
        raise Error("accepted overflow")
    except e:
        assert_equal(String(e), "QueueFull")
    try:
        _ = q.confirm_commit(local, 0)
        raise Error("accepted invalid commit")
    except e:
        assert_equal(String(e), "InvalidCommit")
    expect_empty(q, 99)
    var committed: CommittedReceipt = q.confirm_commit(local, 42)
    assert_equal(committed.commit_epoch, 42)
    var a = q.claim(TestClock(100, 8000), 10)
    assert_equal(Int(a.payload[0]), 65)
    assert_equal(a.lease_epoch, 1)
    expect_empty(q, 109)
    var b = q.claim(TestClock(110, 2), 10)
    assert_equal(b.deadline_mono, 7)
    assert_equal(b.lease_epoch, 2)
    assert_equal(b.job_id, a.job_id)
    for verb in range(2):
        try:
            if verb == 0:
                q.ack(a.job_id, a.lease_epoch)
            else:
                q.nack(a.job_id, a.lease_epoch)
            raise Error("stale mutation accepted")
        except e:
            assert_equal(String(e), "StaleLease")
        expect_empty(q, 110)
    q.nack(b.job_id, b.lease_epoch)
    var c = q.claim(TestClock(111, 3), 10)
    assert_equal(c.lease_epoch, 3)
    q.ack(c.job_id, c.lease_epoch)
    expect_empty(q, 112)
    var next = q.enqueue(data, 115)
    assert_true(next.job_id != local.job_id)
    _ = q.confirm_commit(next, 43)
    expect_empty(q, 115)
    _ = q.enqueue(data, 116)
    var entries: List[Setting] = [
        Setting("Env", "APP_DB__PORT", "5433"),
        Setting("Env", "APP_DB", '{"host":"a","port":5432}'),
    ]
    var s = SettingsSnapshot(entries)
    assert_equal(s.leaf("db.port").value, "5433")
    assert_true('"host":"a"' in s.to_redacted_json())
    assert_equal(s.leaf("db.port").key_name, "APP_DB__PORT")
    assert_equal(s.leaf("db.host").key_name, "APP_DB")
    entries[0].value = "80"
    var detached = s.leaf("db.port")
    detached.value = "443"
    assert_equal(s.leaf("db.port").value, "5433")
    test_sources()
    test_secrets()


def expect_empty(mut q: TaskQueue, utc: Int) raises:
    try:
        _ = q.claim(TestClock(utc, 0), 10)
    except e:
        assert_equal(String(e), "NoReadyJob")
        return
    raise Error("unexpected delivery")


def test_sources() raises:
    var rows: List[Setting] = []
    var names: List[String] = [
        "Defaults",
        "SecretsDir",
        "Dotenv",
        "Env",
        "Init",
        "CLI",
    ]
    for i in range(len(names)):
        rows.insert(0, Setting(names[i].copy(), "APP_PORT", String(i + 1)))
        var s = SettingsSnapshot(rows)
        assert_equal(s.port(), i + 1)
        assert_equal(s.leaf("port").source_kind, names[i])
        var reverse = SettingsSnapshot(rows, "dotenv_wins")
        assert_equal(reverse.port(), 3 if i == 3 else i + 1)
    var valid = SettingsSnapshot([Setting("CLI", "APP_PORT", "65535")])
    assert_equal(valid.port(), 65535)
    for bad in ["0", "65536", "-1", "1 ", "99999999999999999999999"]:
        reject(
            [Setting("CLI", "APP_PORT", bad.copy())], "Invalid positive integer"
        )
    reject(
        [Setting("Init", "APP_NUM_WORKERS", "0")], "Invalid positive integer"
    )
    reject([], "SW212", 65536, ["db__port"])
    var custom = SettingsSnapshot(
        [Setting("Env", "APP_DB.PORT", "6000")],
        flat_aliases=["db__port"],
        env_nested_delimiter=".",
    )
    assert_equal(custom.leaf("db.port").value, "6000")
    reject([Setting("Env", "APP_DB__PORT__X", "1")], "Unknown settings field")


def reject(
    rows: List[Setting],
    reason: String,
    limit: Int = 65536,
    aliases: List[String] = [],
) raises:
    try:
        _ = SettingsSnapshot(rows, "env_wins", limit, aliases.copy())
    except e:
        assert_true("CANARY" not in String(e))
        assert_equal(String(e), reason)
        return
    raise Error("invalid configuration accepted")


def test_secrets() raises:
    var rows: List[Setting] = [
        Setting("SecretsDir", "APP_SECRET", "CANARY\n\r\n")
    ]
    var s = SettingsSnapshot(rows, "env_wins", 9)
    assert_equal(s.leaf("secret").value, "CANARY\n")
    assert_true("CANARY" not in s.to_redacted_json())
    assert_true('"secret":"********"' in s.to_redacted_json())
    reject(rows, "Secret file too large", 8)
    reject(rows, "Invalid secret byte limit", 65537)
    rows.append(Setting("Env", "APP_DB", "CANARY"))
    reject(rows, "Invalid APP_DB")
