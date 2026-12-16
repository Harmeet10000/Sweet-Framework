"""Server settings projection over already-read source values."""

from sweet.json.serializer import Reader, quote


@fieldwise_init
struct Setting(Copyable):
    var source_kind: String
    var key_name: String
    var value: String


def _number(raw: String, maximum: Int) raises -> Int:
    var n = 0
    for b in raw.as_bytes():
        var digit = Int(b) - 48
        if digit < 0 or digit > 9 or n > (maximum - digit) // 10:
            raise Error("Invalid positive integer")
        n = n * 10 + digit
    if n == 0:
        raise Error("Invalid positive integer")
    return n


def _db(mut leaves: Dict[String, Setting], entry: Setting) raises:
    var text = entry.value.copy()
    var r = Reader[origin_of(text)](StringSpan(text))
    r.skip()
    r.expect(123)
    r.skip()
    if not r.take(125):
        while True:
            var key = r.string()
            r.skip()
            r.expect(58)
            r.skip()
            var value: String
            if key == "host":
                value = r.string()
            elif key == "port":
                value = String(r.unsigned())
            else:
                raise Error("Unknown database field")
            leaves["db." + key] = Setting(
                entry.source_kind.copy(), entry.key_name.copy(), value^
            )
            r.skip()
            if r.take(125):
                break
            r.expect(44)
            r.skip()
    r.finish()


struct SettingsSnapshot(Movable):
    var _leaves: Dict[String, Setting]

    def __init__(
        out self,
        entries: List[Setting],
        env_precedence: String = "env_wins",
        max_secret_file_bytes: Int = 65536,
        flat_aliases: List[String] = [],
        env_nested_delimiter: String = "__",
    ) raises:
        if max_secret_file_bytes < 0 or max_secret_file_bytes > 65536:
            raise Error("Invalid secret byte limit")
        if env_precedence != "env_wins" and env_precedence != "dotenv_wins":
            raise Error("Invalid env precedence")
        var fields: Dict[String, String] = {
            "APP_PORT": "port",
            "APP_NUM_WORKERS": "num_workers",
            "APP_SECRET": "secret",
        }
        if not env_nested_delimiter:
            raise Error("Empty nested delimiter")
        # Compile the DB subtree into exact lookups before reading any source.
        var nested: Dict[String, String] = {}
        for child in ["host", "port"]:
            var nested_key = "APP_DB" + env_nested_delimiter + child.upper()
            nested[nested_key] = "db." + child
            fields[nested_key] = nested[nested_key].copy()
        for name in flat_aliases:
            var key = "APP_" + name.upper()
            if key in nested:
                raise Error("SW212")
        var sources: List[String] = [
            "Defaults",
            "SecretsDir",
            "Dotenv",
            "Env",
            "Init",
            "CLI",
        ]
        if env_precedence == "dotenv_wins":
            sources[2] = "Env"
            sources[3] = "Dotenv"
        var leaves: Dict[String, Setting] = {}
        for pair in fields.items():
            var value = String("")
            if pair.value == "port":
                value = "8000"
            elif pair.value == "num_workers":
                value = "1"
            elif pair.value == "db.host":
                value = "localhost"
            elif pair.value == "db.port":
                value = "5432"
            leaves[pair.value] = Setting("Defaults", pair.key.copy(), value^)
        for entry in entries:
            if entry.source_kind not in sources:
                raise Error("Unknown settings source")
        for source in sources:
            # Apply exploded leaves last within each source, regardless of input order.
            for exploded in range(2):
                for entry in entries:
                    if (
                        entry.source_kind != source
                        or Int(entry.key_name in nested) != exploded
                    ):
                        continue
                    var item = entry.copy()
                    if source == "SecretsDir":
                        var n = item.value.byte_length()
                        if n > max_secret_file_bytes:
                            raise Error("Secret file too large")
                        if item.value.endswith("\n"):
                            var cut = 2 if item.value.endswith("\r\n") else 1
                            var trimmed = String(item.value[byte = 0 : n - cut])
                            item.value = trimmed^
                    if item.key_name == "APP_DB":
                        try:
                            _db(leaves, item)
                        except:
                            raise Error("Invalid APP_DB")
                    elif item.key_name in fields:
                        var path = fields[item.key_name].copy()
                        leaves[path] = item^
                    else:
                        raise Error("Unknown settings field")
        _ = _number(leaves["port"].value, 65535)
        _ = _number(leaves["db.port"].value, 65535)
        _ = _number(leaves["num_workers"].value, Int.MAX)
        self._leaves = leaves^

    def leaf(self, path: String) raises -> Setting:
        if path not in self._leaves:
            raise Error("Unknown settings field")
        return self._leaves[path].copy()

    def port(self) raises -> Int:
        return _number(self._leaves["port"].value, 65535)

    def num_workers(self) raises -> Int:
        return _number(self._leaves["num_workers"].value, Int.MAX)

    def to_redacted_json(self) raises -> String:
        return (
            '{"port":'
            + String(self.port())
            + ',"num_workers":'
            + String(self.num_workers())
            + ',"db":{"host":'
            + quote(self._leaves["db.host"].value)
            + ',"port":'
            + String(_number(self._leaves["db.port"].value, 65535))
            + '},"secret":"********"}'
        )
