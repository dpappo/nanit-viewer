"""Private, atomic storage for the account's rotating session tokens."""
import json
import os
from pathlib import Path
import tempfile


class TokenStore:
    def __init__(self, directory: Path):
        directory.mkdir(parents=True, exist_ok=True, mode=0o700)
        directory.chmod(0o700)
        self.path = directory / "tokens.json"

    def save(self, access_token: str, refresh_token: str) -> None:
        descriptor, name = tempfile.mkstemp(dir=self.path.parent, prefix=".tokens-")
        temporary = Path(name)
        try:
            with os.fdopen(descriptor, "w") as stream:
                json.dump({"access_token": access_token, "refresh_token": refresh_token}, stream)
                stream.flush()
                os.fsync(stream.fileno())
            temporary.replace(self.path)
        finally:
            temporary.unlink(missing_ok=True)

    def load(self) -> dict | None:
        try:
            data = json.loads(self.path.read_text())
            if all(isinstance(data.get(key), str) and data[key]
                   for key in ("access_token", "refresh_token")):
                self.path.chmod(0o600)
                return data
        except (FileNotFoundError, ValueError, TypeError, AttributeError):
            pass
        return None

    def clear(self) -> None:
        self.path.unlink(missing_ok=True)
