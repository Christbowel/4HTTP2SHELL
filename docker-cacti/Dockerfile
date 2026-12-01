FROM debian:bookworm-slim

ENV DEBIAN_FRONTEND=noninteractive
ENV CACTI_VERSION=1.2.31

RUN apt-get update && apt-get install -y --no-install-recommends \
    apache2 \
    libapache2-mod-php \
    php php-mysql php-snmp php-xml php-mbstring php-gd \
    php-gmp php-intl php-curl php-ldap php-zip \
    mariadb-client \
    rrdtool \
    snmp snmpd libsnmp-dev \
    wget ca-certificates \
    cron \
    patch \
    && rm -rf /var/lib/apt/lists/*

RUN php -v | head -1

WORKDIR /tmp
RUN wget -q "https://github.com/Cacti/cacti/archive/refs/tags/release/${CACTI_VERSION}.tar.gz" \
        -O cacti.tar.gz \
    && tar xzf cacti.tar.gz \
    && mv cacti-release-${CACTI_VERSION} /opt/cacti \
    && rm cacti.tar.gz

RUN chown -R www-data:www-data /opt/cacti/resource /opt/cacti/scripts \
    && mkdir -p /opt/cacti/rra /opt/cacti/log \
    && chown -R www-data:www-data /opt/cacti/rra /opt/cacti/log /opt/cacti/cache \
    && chmod -R 775 /opt/cacti/rra /opt/cacti/log /opt/cacti/cache

COPY cacti-apache.conf /etc/apache2/conf-available/cacti.conf
RUN a2enconf cacti && a2enmod rewrite

COPY entrypoint.sh /entrypoint.sh
RUN chmod +x /entrypoint.sh

EXPOSE 80

ENTRYPOINT ["/entrypoint.sh"]
