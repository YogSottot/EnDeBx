#!/usr/bin/env python3
import hashlib
import os
from pathlib import Path
import subprocess
import tarfile
import tempfile

import jinja2
import yaml


ROOT = Path(__file__).resolve().parents[2]
ROLE = ROOT / "vm_menu/ansible/playbooks/roles/cloudweeb.maldet"


def main():
    with tempfile.TemporaryDirectory(prefix="endebx-yara-") as directory:
        work = Path(directory)
        binary = work / "yr"
        completion = work / "completion"
        updater = work / "update"
        archive = work / "v1.22.0/yara-x-v1.22.0-x86_64-unknown-linux-gnu.tar.gz"
        archive.parent.mkdir()
        defaults = yaml.safe_load((ROLE / "defaults/main.yml").read_text())
        assert defaults["maldet_yara_x_version"] == "1.22.0"
        candidate = work / "candidate"
        candidate.write_text("""#!/bin/bash
if [[ "$1" == "${FAIL_AT:-}" ]]; then exit "${FAIL_RC:-132}"; fi
case "$1" in
    --version) echo "yara-x-cli 1.22.0" ;;
    completion) echo "completion 1.22.0" ;;
    scan) echo "smoke $3" ;;
    *) exit 2 ;;
esac
""")
        candidate.chmod(0o755)
        with tarfile.open(archive, "w:gz") as bundle:
            bundle.add(candidate, arcname="yr")
        payload = archive.read_bytes()
        defaults.update(maldet_yara_x_sha256=hashlib.sha256(payload).hexdigest(),
                        maldet_yara_x_binary_path=str(binary),
                        maldet_yara_x_update_script_path=str(updater))
        template = jinja2.Template((ROLE / "templates/update_yara_x.sh.j2").read_text())
        script = template.render(**defaults).replace("/etc/bash_completion.d/yara", str(completion))
        assert "releases/latest" not in script
        updater.write_text(script.replace("https://github.com/VirusTotal/yara-x/releases/download", work.as_uri()))
        updater.chmod(0o755)

        def update(stage="", status=132, expected=0):
            result = subprocess.run([updater], capture_output=True, text=True,
                                    env=dict(os.environ, FAIL_AT=stage, FAIL_RC=str(status)))
            assert result.returncode == expected, result.stdout + result.stderr
            return result

        archive.write_bytes(payload + b"bad checksum")
        assert "checksum mismatch" in update(expected=1).stderr
        assert not binary.exists()
        archive.write_bytes(payload)
        for stage in ("--version", "completion", "scan"):
            assert "SIGILL" in update(stage, expected=132).stderr
            assert not binary.exists() and not completion.exists()
        update("scan", status=2, expected=1)
        assert not binary.exists()
        print("PASS: incompatible releases rejected, ordinary errors stay fatal")

        binary.write_text(candidate.read_text().replace("1.22.0", "1.25.0").replace("FAIL_AT", "OLD_FAIL_AT"))
        binary.chmod(0o755)
        assert "Keeping working" in update("completion").stderr
        assert "1.25.0" in binary.read_text() and "1.25.0" in completion.read_text()
        assert "UPDATED:" in update().stdout
        assert "1.22.0" in binary.read_text() and "1.22.0" in completion.read_text()
        archive.unlink()
        assert "already up to date" in update().stdout
        archive.write_bytes(payload)
        print("PASS: verify checksum, preserve working CLI, pin 1.22.0, repeat offline")

        # Run the role's error handling with local stand-ins for APT and /usr/bin/yara.
        tasks = yaml.safe_load((ROLE / "tasks/install_yara_x.yml").read_text())[1:]
        block = tasks[1]["block"]
        package = next(t for t in block if "ansible.builtin.apt" in t)
        assert package.pop("ansible.builtin.apt") == {"name": "yara", "state": "present"}
        package["ansible.builtin.debug"] = {"msg": "fixture install yara"}
        verify = next(t for t in block if "ansible.builtin.command" in t)
        assert verify["ansible.builtin.command"] == "/usr/bin/yara --version"
        verify["ansible.builtin.command"] = "echo 4.5.5"
        cleanup = next(t for t in block if "ansible.builtin.file" in t)
        assert cleanup["loop"] == ["{{ maldet_yara_x_binary_path }}", "/etc/bash_completion.d/yara"]
        cleanup["loop"][1] = str(completion)
        play = [{"hosts": "localhost", "gather_facts": False, "vars": defaults,
                 "environment": {"FAIL_AT": "--version", "FAIL_RC": "{{ failure_code }}"}, "tasks": tasks}]
        playbook = work / "play.yml"
        playbook.write_text(yaml.safe_dump(play))
        for code in (2, 132):
            result = subprocess.run(
                ["ansible-playbook", "-i", "localhost,", "-c", "local", str(playbook), "-e", f"failure_code={code}"],
                env=dict(os.environ, ANSIBLE_LOCAL_TEMP=str(work / "local"), ANSIBLE_REMOTE_TEMP=str(work / "remote")),
                capture_output=True, text=True,
            )
            output = result.stdout + result.stderr
            assert (result.returncode == 0) == (code == 132), output
            assert ("fixture install yara" in output) == (code == 132), output
            assert binary.exists() == completion.exists() == (code != 132), output
        print("PASS: only SIGILL triggers APT fallback and stale yr cleanup")


if __name__ == "__main__":
    main()
