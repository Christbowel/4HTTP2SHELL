#!/bin/bash
set -e

DB_HOST="${DB_HOST:-db}"
DB_NAME="${DB_NAME:-cacti}"
DB_USER="${DB_USER:-cactiuser}"
DB_PASS="${DB_PASS:-cactiuser}"

CACTI_DIR="/opt/cacti"

echo "[*] Waiting for MariaDB..."
until mariadb -h"$DB_HOST" -u"$DB_USER" -p"$DB_PASS" -e "SELECT 1" "$DB_NAME" &>/dev/null; do
    sleep 2
done
echo "[+] MariaDB is ready"

# Write Cacti config.php FIRST so CLI tools can connect
cat > "$CACTI_DIR/include/config.php" <<EOCFG
<?php
\$database_type     = 'mysql';
\$database_default  = '$DB_NAME';
\$database_hostname = '$DB_HOST';
\$database_username = '$DB_USER';
\$database_password = '$DB_PASS';
\$database_port     = '3306';
\$database_retries  = 5;
\$database_ssl      = false;
\$database_ssl_key  = '';
\$database_ssl_cert = '';
\$database_ssl_ca   = '';
\$database_persist  = false;

\$poller_id = 1;
\$url_path  = '/cacti/';

\$cacti_session_name = 'Cacti';
\$cacti_db_session   = false;
EOCFG
echo "[+] config.php written"

# Check if DB is already initialized
TABLE_COUNT=$(mariadb -h"$DB_HOST" -u"$DB_USER" -p"$DB_PASS" -N -e \
    "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema='$DB_NAME';" 2>/dev/null || echo "0")

if [ "$TABLE_COUNT" -lt 10 ]; then
    echo "[*] Importing Cacti schema..."
    mariadb -h"$DB_HOST" -u"$DB_USER" -p"$DB_PASS" "$DB_NAME" < "$CACTI_DIR/cacti.sql"
    echo "[+] Schema imported"

    # Timezone tables
    mariadb -h"$DB_HOST" -uroot -prootpass -e "GRANT SELECT ON mysql.time_zone_name TO '$DB_USER'@'%';" 2>/dev/null || true
    mariadb-tzinfo-to-sql /usr/share/zoneinfo | mariadb -h"$DB_HOST" -uroot -prootpass mysql 2>/dev/null || true

    # Set the version so Cacti doesn't redirect to the installer
    mariadb -h"$DB_HOST" -u"$DB_USER" -p"$DB_PASS" "$DB_NAME" -e \
        "DELETE FROM version; INSERT INTO version (cacti) VALUES ('1.2.31');" 2>/dev/null

    echo "[*] Configuring Cacti settings..."
    mariadb -h"$DB_HOST" -u"$DB_USER" -p"$DB_PASS" "$DB_NAME" <<'EOSQL'
REPLACE INTO settings (name, value) VALUES
    ('install_complete', '1'),
    ('install_started', '1'),
    ('install_theme', 'modern'),
    ('default_site', '1'),
    ('path_cactilog', '/opt/cacti/log/cacti.log'),
    ('path_stderrlog', '/opt/cacti/log/cacti_stderr.log'),
    ('path_php_binary', '/usr/bin/php'),
    ('path_snmpwalk', '/usr/bin/snmpwalk'),
    ('path_snmpget', '/usr/bin/snmpget'),
    ('path_snmpbulkwalk', '/usr/bin/snmpbulkwalk'),
    ('path_snmpgetnext', '/usr/bin/snmpgetnext'),
    ('path_snmptrap', '/usr/sbin/snmptrap'),
    ('path_rrdtool', '/usr/bin/rrdtool'),
    ('path_webroot', '/opt/cacti'),
    ('realtime_cache_path', '/opt/cacti/cache/realtime'),
    ('poller_type', '1'),
    ('poller_interval', '300'),
    ('auth_method', '1'),
    ('guest_user', 'guest'),
    ('rrdtool_version', 'rrd-1.8.x'),
    ('log_destination', '1'),
    ('max_title_length', '80');

UPDATE user_auth SET enabled = 'on' WHERE username = 'guest';

INSERT IGNORE INTO user_auth_realm (realm_id, user_id)
    SELECT 7, id FROM user_auth WHERE username = 'guest';
INSERT IGNORE INTO user_auth_realm (realm_id, user_id)
    SELECT 20, id FROM user_auth WHERE username = 'guest';
INSERT IGNORE INTO user_auth_realm (realm_id, user_id)
    SELECT 25, id FROM user_auth WHERE username = 'guest';

INSERT IGNORE INTO sites (id, name) VALUES (1, 'Default Site');
EOSQL
    echo "[+] Settings configured, guest user enabled"

    # Import the Local Linux Machine template package
    echo "[*] Importing Local Linux Machine template..."
    cd "$CACTI_DIR"
    php -q cli/import_package.php \
        --filename=install/templates/Local_Linux_Machine.xml.gz \
        --with-profile 2>&1 | grep -E "success|new|Device Template"

    # Add localhost device
    echo "[*] Adding localhost device..."
    php -q cli/add_device.php \
        --description="Local Linux Machine" \
        --ip=127.0.0.1 \
        --template=1 \
        --avail=none \
        --version=0 \
        2>&1

    # Add graphs
    echo "[*] Adding graphs..."
    HOSTID=$(mariadb -h"$DB_HOST" -u"$DB_USER" -p"$DB_PASS" -N -e \
        "SELECT id FROM host ORDER BY id LIMIT 1;" "$DB_NAME" 2>/dev/null || echo "1")

    php -q cli/add_graphs.php --host-id=$HOSTID --graph-type=cg --graph-template-id=1 2>&1 || true
    php -q cli/add_graphs.php --host-id=$HOSTID --graph-type=cg --graph-template-id=2 2>&1 || true
    php -q cli/add_graphs.php --host-id=$HOSTID --graph-type=cg --graph-template-id=3 2>&1 || true

    # Run poller to populate poller_item
    echo "[*] Running initial poller..."
    php -q poller.php --force 2>&1 | tail -1

    # Fix permissions
    chmod -R 777 /opt/cacti/log/ /opt/cacti/cache/
    mkdir -p /opt/cacti/cache/realtime
    chmod 777 /opt/cacti/cache/realtime
    chown -R www-data:www-data /opt/cacti/log/ /opt/cacti/cache/ /opt/cacti/rra/

    echo "[+] Initial setup complete"
else
    echo "[+] Database already initialized ($TABLE_COUNT tables)"
fi

# Cron for poller
echo "*/5 * * * * www-data php $CACTI_DIR/poller.php > /dev/null 2>&1" > /etc/cron.d/cacti
chmod 0644 /etc/cron.d/cacti

echo "[*] Starting cron..."
service cron start

echo "[*] Starting SNMP daemon..."
service snmpd start 2>/dev/null || true

# Status
GUEST_ID=$(mariadb -h"$DB_HOST" -u"$DB_USER" -p"$DB_PASS" -N -e \
    "SELECT id FROM user_auth WHERE username='guest';" "$DB_NAME" 2>/dev/null || echo "?")
POLLER_COUNT=$(mariadb -h"$DB_HOST" -u"$DB_USER" -p"$DB_PASS" -N -e \
    "SELECT COUNT(*) FROM poller_item;" "$DB_NAME" 2>/dev/null || echo "?")
GRAPH_COUNT=$(mariadb -h"$DB_HOST" -u"$DB_USER" -p"$DB_PASS" -N -e \
    "SELECT COUNT(*) FROM graph_local;" "$DB_NAME" 2>/dev/null || echo "?")

echo ""
echo "============================================"
echo "  Cacti 1.2.31 - Ready for CVE reproduction"
echo "============================================"
echo "  URL:          http://localhost:8880/cacti/"
echo "  Admin:        admin / admin"
echo "  Guest user:   guest (id=$GUEST_ID, enabled)"
echo "  Graphs:       $GRAPH_COUNT"
echo "  Poller items: $POLLER_COUNT"
echo "============================================"
echo ""
echo "  Exploit: python3 exploit_prod.py http://localhost:8880/cacti"
echo ""

echo "[*] Starting Apache in foreground..."
exec apachectl -D FOREGROUND
