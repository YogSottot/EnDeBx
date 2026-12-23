#!/usr/bin/env python3
import http.client
import os
from pathlib import Path
import socket
import subprocess
import tempfile
import time

import yaml


ROOT = Path(__file__).resolve().parents[2]
PLAYBOOKS = ROOT / "vm_menu/ansible/playbooks"
DOMAINS = ("off.test", "on.test", "query.test")


def configure_sites(tmp):
    (tmp / "roles").symlink_to(PLAYBOOKS / "roles")
    (tmp / "bx/maps").mkdir(parents=True)
    for domain in DOMAINS:
        (tmp / "bx/site_settings" / domain).mkdir(parents=True)
    settings = tmp / "bx/site_settings/on.test"
    custom = settings / "redirects.conf"
    custom.write_text("# custom rules\n")
    options = dict.fromkeys(("seo_force_https", "seo_remove_www", "seo_add_slash",
                             "seo_merge_slashes", "seo_remove_empty_query",
                             "seo_remove_trailing_space", "seo_remove_index"), "Y")

    def configure(domain, **values):
        return {"import_tasks": str(PLAYBOOKS / "tasks/seo_redirects.yaml"),
                "vars": {"domain": domain, **values}}

    # Certificate issuance must only enable HTTPS, including for the default site.
    options["seo_force_https"] = "N"
    play = [{"hosts": "localhost", "gather_facts": False,
             "vars": {"path_nginx": str(tmp / "bx")},
             "tasks": [configure("off.test"),
                       {"ansible.builtin.lineinfile": {
                           "path": str(tmp / "bx/maps/canonical-redirect.conf"),
                           "insertafter": "^geo ",
                           "line": "    203.0.113.42/32 1;",
                       }},
                       configure("on.test"),
                       configure("on.test", seo_edit=True, **options),
                       configure("cert.test", seo_site="on.test", seo_enable_https=True,
                                 seo_force_https="Y"),
                       configure("on.test"),
                       configure("query.test", seo_remove_empty_query="Y")]}]
    path = tmp / "test.yml"
    path.write_text(yaml.safe_dump(play))
    subprocess.run(["ansible-playbook", "-i", "localhost,", "-c", "local", str(path)],
                   env={**os.environ, "ANSIBLE_LOCAL_TEMP": str(tmp / "local"),
                        "ANSIBLE_REMOTE_TEMP": str(tmp / "remote")}, check=True)
    assert custom.read_text() == "# custom rules\n"
    assert len(list(settings.glob("redirects*.conf"))) == 2


def check_menu(tmp):
    # Keep the custom filename collision and change just one of the saved flags.
    script = r"""
        source vm_menu/bash_scripts/config.sh
        source vm_menu/bash_scripts/functions.sh
        BS_PATH_NGINX="$1/bx"
        clear() { :; }
        site_root="$1"
        list_sites() {
            ARR_ALL_USERS_DIR_SITES=(on.test off.test)
            ARR_ALL_USERS_DIR_SITES_DATA[0,doc_root]="$site_root/on.test"
            ARR_ALL_USERS_DIR_SITES_DATA[1,doc_root]="$site_root/off.test"
        }
        main_menu() { return 0; }
        press_any_key_to_return_menu() { :; }
        run_ansible_playbook() { echo "$@"; }
        menu_edit_sites
    """
    answers = ["5", "on.test", "", "", "n", "", "", "", "", "y", "0"]
    result = subprocess.run(["bash", "-c", script, "bash", str(tmp)], cwd=ROOT,
                            input="\n".join(answers) + "\n", text=True, capture_output=True, check=True)
    assert "5) Configure SEO redirects" in result.stdout and "10) Configure SEO redirects" not in result.stdout
    assert "configure_seo_redirects.yaml" in result.stdout, result.stdout
    assert "domain=on.test" in result.stdout and "seo_add_slash=N" in result.stdout
    assert result.stdout.count("=Y") == 6, result.stdout
    (tmp / "off.test").mkdir()
    (tmp / "off.test/.htsecure").touch()
    answers = ["5", str(tmp / "off.test"), "", "", "", "", "", "", "", "y", "0"]
    result = subprocess.run(["bash", "-c", script, "bash", str(tmp)], cwd=ROOT, timeout=5,
                            input="\n".join(answers) + "\n", text=True, capture_output=True, check=True)
    assert "seo_force_https=Y" in result.stdout and result.stdout.count("=Y") == 1, result.stdout


def check_nginx(tmp):
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        port = sock.getsockname()[1]
    (tmp / "existing").mkdir()
    servers = "".join(f"""
        server {{
            listen 127.0.0.1:{port};
            server_name {domain} www.{domain};
            root {tmp};
            include bx/site_settings/{domain}/*.conf;
            location / {{ return 204; }}
        }}""" for domain in DOMAINS)
    (tmp / "nginx.conf").write_text(f"""
        pid nginx.pid;
        error_log stderr;
        events {{}}
        http {{
            access_log off;
            set_real_ip_from 127.0.0.1;
            real_ip_header X-Real-IP;
            client_body_temp_path body;
            proxy_temp_path proxy;
            fastcgi_temp_path fastcgi;
            scgi_temp_path scgi;
            uwsgi_temp_path uwsgi;
            include bx/maps/*.conf;
            {servers}
        }}
    """)
    command = ["nginx", "-p", str(tmp), "-c", "nginx.conf", "-e", "stderr"]
    subprocess.run(command + ["-t"], check=True)
    process = subprocess.Popen(command + ["-g", "daemon off; master_process off;"])

    def check(uri, target=None, host="on.test", method="GET", source="127.0.0.1"):
        conn = http.client.HTTPConnection("127.0.0.1", port, timeout=3)
        conn.request(method, uri, headers={"Host": host, "X-Real-IP": source})
        response = conn.getresponse()
        actual = response.status, response.getheader("Location")
        conn.close()
        assert actual == (308 if target else 204, target), (method, host, uri, actual, target)

    try:
        for _ in range(100):
            try:
                check("/")
                break
            except ConnectionRefusedError:
                time.sleep(0.02)
        check("/a//index.php?", host="www.off.test", source="127.0.0.2")
        check("/a//index.php?", "http://www.query.test/a//index.php",
              host="www.query.test", source="127.0.0.2")
        check("/a?", "http://query.test/a", host="query.test")
        check("/a//index.php?", "https://on.test/a/", host="www.on.test")
        for source in ("203.0.113.42", "10.0.0.0", "10.255.255.255", "172.16.0.0", "172.31.255.255",
                       "192.168.0.0", "192.168.255.255", "127.0.0.1"):
            check("/a", "http://on.test/a/", source=source)
        for source in ("9.255.255.255", "11.0.0.0", "172.15.255.255", "172.32.0.0",
                       "192.167.255.255", "192.169.0.0", "127.0.0.2"):
            check("/a", "https://on.test/a/", source=source)
        check("/a%2Fb", "http://on.test/a%2Fb/", method="HEAD")
        check("/a%2Fb//index.html?q=x%20y&url=//", "http://on.test/a%2Fb/?q=x%20y&url=//")
        check("/a%20b///a//b//index.php", "http://on.test/a%20b/a/b/")
        check("/a///b//c", "http://on.test/a/b/c/")
        check("/a/%20/?q=1", "http://on.test/a/?q=1")
        check("/a?", "http://on.test/a/")
        check("/a/?", "http://on.test/a/")
        check("/a/%20/index.php?", "http://on.test/a/")
        check("/index.php", "http://on.test/")
        check("/a", method="POST")
        for uri in ("/existing", "/a?q=1", "/a/", "/file.txt", "/auth/?",
                    "/bitrix/admin", "/personal", "/upload/x", "/opensearch", "/pad"):
            check(uri)
    finally:
        process.terminate()
        process.wait(timeout=5)


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="endebx-seo-") as directory:
        configure_sites(Path(directory))
        check_menu(Path(directory))
        check_nginx(Path(directory))
    print("PASS: SEO redirects")
