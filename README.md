# 4HTTP2SHELL

**Cacti 1.2.31 Unauthenticated Remote Code Execution**

GHSA-5x85-g4vc-gq53

![4HTTP2SHELL PoC](poc-image.png)

## Vulnerability

This is a full kill chain. Three HTTP requests turn a default Cacti install into a remote shell. Zero credentials needed. The guest account does all the work.

The guest user can write to the database without any validation. The poisoned value gets injected into a raw SQL query. The SQL query overwrites a command that the poller executes blindly. Game over.

**Step 1: Poison** (`auth_profile.php`)

The guest user writes an arbitrary value into `settings_user` via `update_data`. The setting `preview_graphs_per_page` has no `FILTER_VALIDATE_INT`. No type check. No sanitization. The value goes straight into the database. The CSRF token can be extracted from any page.

**Step 2: Inject** (`graph_view.php`)

The poisoned value lands in a SQL `LIMIT` clause. The filter only validates `$_REQUEST` values. It never validates defaults. PDO emulated prepares allow stacked statements. The attacker appends `UPDATE poller_item SET arg1=...` and it executes.

**Step 3: Execute** (`graph_realtime.php`)

The realtime poller reads `poller_item.arg1` and passes it directly to `popen()`. The attacker's command runs as `www-data`. Full RCE.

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

Cacti runs at **http://localhost:8880/cacti/**

## Usage

```bash
pip install requests
python3 exploit.py http://localhost:8880/cacti
```

The exploit does everything automatically:
1. Checks guest access
2. Extracts a CSRF token
3. Finds a valid `local_graph_id`
4. Poisons `preview_graphs_per_page` with a stacked SQL UPDATE
5. Triggers the second-order SQLi via the graph preview page
6. Triggers command execution via the realtime poller

You get an interactive shell. Each command sends 6 HTTP requests.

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

This tool is for **authorized security testing and educational purposes only**. Only use it against systems you own or have explicit written permission to test. Unauthorized access to computer systems is illegal. The author takes no responsibility for misuse. You are responsible for your own actions.

## Author

christbowel
