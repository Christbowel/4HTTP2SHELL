# 4HTTP2SHELL

**Cacti 1.2.31 — Guest-to-RCE (Unauthenticated)**

GHSA-5x85-g4vc-gq53

![4HTTP2SHELL PoC](poc-image.png)

## Vulnerability

A three-step chain in Cacti 1.2.31 allows an unauthenticated attacker to achieve Remote Code Execution through the guest account. No credentials are needed — only guest access (enabled by default in many deployments).

**Step 1 — Setting poisoning** (`auth_profile.php`). The `update_data` action allows the guest user to write arbitrary values into `settings_user`. The setting `preview_graphs_per_page` is stored raw — no `FILTER_VALIDATE_INT`, no type check. The CSRF token required for the POST can be extracted from any page response.

**Step 2 — Second-order SQL injection** (`graph_view.php`). When the `graphs` parameter is absent from the request, `validate_store_request_vars()` loads the default from `read_user_setting('preview_graphs_per_page')` — the poisoned value. The filter is only applied to `$_REQUEST` values, never to defaults. The poisoned string lands in a `LIMIT` clause, and PDO's emulated prepares (default in PHP) allow stacked statements. The appended `UPDATE poller_item SET arg1=...` executes.

**Step 3 — Code execution** (`graph_realtime.php`). The realtime poller reads `poller_item.arg1` for the data sources linked to a graph and passes it to `exec_poll()` → `popen()`. The attacker's command runs as `www-data`.

![Cacti 1.2.31](cacti-login-page.png)

## Setup

Deploy a real Cacti 1.2.31 instance with MariaDB:

```bash
cd docker-cacti
docker compose up -d
```

Wait until the logs show `Poller items: 5`:

```bash
docker compose logs -f cacti
```

Cacti will be available at **http://localhost:8880/cacti/**

## Usage

```bash
pip install requests
python3 exploit.py http://localhost:8880/cacti
```

The exploit:
1. Checks guest access
2. Extracts a CSRF token
3. Auto-discovers a valid `local_graph_id`
4. Poisons `preview_graphs_per_page` with a stacked SQL UPDATE
5. Triggers the second-order SQLi via the graph preview page
6. Triggers command execution via the realtime poller

An interactive pseudo-shell is provided. Each command costs 6 HTTP requests (poison → sqli → exec → write → copy → fetch).

```
$ python3 exploit.py http://target/cacti

  4HTTP2ROOT / 4HTTP2SHELL - Cacti 1.2.31 Guest-to-RCE

  [1/5] Checking guest access... OK
  [2/5] Extracting CSRF token... sid:d84f8aaf198b6d2b...
  [3/5] Discovering graph targets... local_graph_id=1
  [4/5] Poisoning settings_user + triggering SQLi... OK
  [5/5] Triggering RCE via realtime poller... RCE CONFIRMED

  $ id
  uid=33(www-data) gid=33(www-data) groups=33(www-data)

  cacti $ whoami
  www-data
```

## Disclaimer

This tool is provided for **authorized security testing and educational purposes only**. Use it only against systems you own or have explicit written permission to test. Unauthorized access to computer systems is illegal. The author assumes no liability for misuse of this software. By using this tool you agree that you are solely responsible for your actions.

## Author

christbowel
