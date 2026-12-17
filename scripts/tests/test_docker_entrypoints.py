"""Exercise production startup with no AWS credentials, database or web servers."""

import subprocess
import tempfile
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[2]


class DockerEntrypoints(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.directory = Path(tmp.name)
        self.calls = self.directory / "calls"
        self.calls.touch()

    def stub(self, name, body):
        executable = self.directory / name
        executable.write_text("#!/bin/bash\n" + body + "\n")
        executable.chmod(0o700)

    def start(self, app, **env):
        source = (ROOT / app / "docker-entrypoint.sh").read_text()
        script = self.directory / "entrypoint.sh"
        script.write_text(
            source.replace("/app/.verify-schema-only", "./.verify-schema-only")
        )
        # Only stubs can be found. Never inherit the developer's environment.
        result = subprocess.run(
            ["/bin/bash", str(script)],
            cwd=self.directory,
            env={"PATH": str(self.directory), **env},
            capture_output=True,
            text=True,
            timeout=5,
        )
        return result, self.calls.read_text().splitlines()

    def django(self, *, verify_only, check_status=0, **env):
        if verify_only:
            (self.directory / ".verify-schema-only").touch()
        self.stub("aws", "echo stub")
        self.stub("python3", "echo stub")
        self.stub(
            "python",
            """
            echo "$*" >> calls
            if [[ "$*" == "manage.py migrate --check" ]]; then
                exit "$CHECK_STATUS"
            fi
        """,
        )
        self.stub("gunicorn", "echo gunicorn >> calls")
        return self.start("maplocation", CHECK_STATUS=str(check_status), **env)

    def test_parallel_environment_checks_schema_without_writing_data(self):
        result, calls = self.django(verify_only=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(
            calls,
            [
                "manage.py migrate --check",
                "manage.py collectstatic --noinput --clear",
                "gunicorn",
            ],
        )

    def test_cutover_setting_checks_schema_and_halts_on_pending_migrations(self):
        result, calls = self.django(
            verify_only=False, check_status=1, KINDD_VERIFY_SCHEMA_ONLY="1"
        )
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(calls, ["manage.py migrate --check"])

    def test_pending_migrations_prevent_startup(self):
        result, calls = self.django(verify_only=True, check_status=1)
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(calls, ["manage.py migrate --check"])

    def test_regular_deployment_still_migrates_and_imports(self):
        result, calls = self.django(verify_only=False)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(
            calls,
            [
                "manage.py fix_migrations",
                "manage.py migrate --noinput",
                "manage.py collectstatic --noinput --clear",
                "manage.py populate_san_gabriel_zips",
                "manage.py populate_pasadena_zips",
                "manage.py import_regional_center_providers "
                "--file data/Pasadena Provider List.xlsx --area Pasadena",
                "manage.py import_regional_center_providers "
                "--file data/San Gabriel Pomona Provider List.xlsx "
                "--regional-center San Gabriel",
                "gunicorn",
            ],
        )

    def mcp(self, **env):
        self.stub(
            "python3",
            """
            echo lookup >> calls
            printf '%s\\n' "$LOOKUP_VALUE"
            exit "${LOOKUP_STATUS:-0}"
        """,
        )
        self.stub(
            "uvicorn",
            """
            echo uvicorn >> calls
            [[ "$KINDD_MCP_AUTH_TOKEN" == "test-token" ]]
        """,
        )
        return self.start("kindd_mcp", **env)

    def test_missing_token_and_empty_lookup_prevent_startup(self):
        result, calls = self.mcp()
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(calls, ["lookup"])

    def test_failed_lookup_prevents_startup_even_if_it_printed_a_value(self):
        result, calls = self.mcp(LOOKUP_VALUE="test-token", LOOKUP_STATUS="1")
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(calls, ["lookup"])

    def test_blank_environment_token_is_replaced_by_fetched_token(self):
        result, calls = self.mcp(KINDD_MCP_AUTH_TOKEN="", LOOKUP_VALUE="test-token")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(calls, ["lookup", "uvicorn"])

    def test_supplied_token_skips_lookup(self):
        result, calls = self.mcp(KINDD_MCP_AUTH_TOKEN="test-token")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(calls, ["uvicorn"])


if __name__ == "__main__":
    unittest.main()
