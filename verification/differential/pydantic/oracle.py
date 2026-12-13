"""Offline reference generator. Use only the pinned, isolated test environment."""

import json
import os
import sys
import tempfile
from contextlib import contextmanager
from pathlib import Path
from typing import Annotated

import pydantic as p
import pydantic_settings as s

here = Path(__file__).resolve().parent


class Record(p.BaseModel, extra="allow"):
    value: int | None
    count: int = 1


class Nested(p.BaseModel):
    port: int
    name: str = "db"


class Settings(s.BaseSettings):
    model_config = s.SettingsConfigDict(env_prefix="TEST_", env_nested_delimiter="__")
    db: Nested
    limit: int = 1


@contextmanager
def empty_environment():
    snapshot = dict(os.environ)
    try:
        os.environ.clear()
        yield
    finally:
        os.environ.clear()
        os.environ.update(snapshot)


def capture():
    results = {}
    for i, data in enumerate(
        [
            {},
            {"value": None},
            {"value": "2", "spare": True},
            {"value": 0, "count": 1},
            {"value": "x"},
        ]
    ):
        try:
            m = Record.model_validate(data)
            results[f"record-{i}"] = [
                m.model_dump(),
                m.model_dump(exclude_unset=True),
                sorted(m.model_fields_set),
            ]
        except p.ValidationError as e:
            results[f"record-{i}"] = [
                [err["type"], list(err["loc"])] for err in e.errors()
            ]
    results["smart"] = p.TypeAdapter(int | str).validate_python("1")
    results["left"] = p.TypeAdapter(
        Annotated[int | str, p.Field(union_mode="left_to_right")]
    ).validate_python("1")
    with tempfile.TemporaryDirectory() as t, empty_environment():
        folder = Path(t)
        secret = folder / "test_limit"
        env = folder / "test.env"
        options = {"_secrets_dir": folder, "_env_file": env, "db": {"port": 9}}

        def get(**kwargs):
            return Settings(**options, **kwargs).limit

        order = [get()]
        secret.write_text("2")
        order.append(get())
        env.write_text("TEST_LIMIT=3\n")
        order.append(get())
        os.environ["TEST_LIMIT"] = "4"
        order.extend(
            [get(), get(limit=5), get(limit=5, _cli_parse_args=["--limit", "6"])]
        )
        results["precedence"] = order
        os.environ.update(TEST_DB='{"port":1,"name":"keep"}', TEST_DB__PORT="2")
        results["merged"] = Settings().db.model_dump()
        results["init"] = get(limit=7)
        results["deep"] = Settings(db={"name": "override"}).db.model_dump()
    return results


def inventory():
    result = {"versions": [p.__version__, s.__version__]}
    for module in [p, s]:
        result[module.__name__] = sorted(module.__all__)
    for obj in (p.ConfigDict, s.SettingsConfigDict):
        result[obj.__name__] = sorted(obj.__annotations__)
    for obj in (
        p.BaseModel,
        p.TypeAdapter,
        s.BaseSettings,
        s.CliApp,
        s.PydanticBaseSettingsSource,
    ):
        result[obj.__name__] = sorted(
            name for name in dir(obj) if not name.startswith("_")
        )
    return result


if __name__ == "__main__":
    if sys.argv[1:] not in ([], ["--record"]):
        raise SystemExit("oracle.py [--record]")
    for name, values in [("surface", inventory()), ("cases", capture())]:
        path = here / (name + ".json")
        text = json.dumps(values, indent=2, sort_keys=True) + "\n"
        if sys.argv[1:] == ["--record"]:
            path.write_text(text)
        elif path.read_text() != text:
            raise SystemExit(f"review drift in {name}")
        print(name, len(values))
