#!/usr/bin/env bash
# Pterodactyl panel + Blueprint + bundled extensions. Ubuntu 22.04 / 24.04, run as root.
set -euo pipefail
SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"; P=/var/www/pterodactyl
die() { echo "✖ $*" >&2; exit 1; }
step() { echo; echo "❯ $*"; }
trap 'echo "✖ Failed at line $LINENO. Fix the error above, then run again." >&2' ERR
[[ $EUID -eq 0 ]] || die "Run as root (sudo)."
. /etc/os-release
[[ $ID == ubuntu && $VERSION_ID =~ ^(22|24)\.04$ ]] || die "Ubuntu 22.04 or 24.04 required."
export DEBIAN_FRONTEND=noninteractive COMPOSER_ALLOW_SUPERUSER=1

if [[ ! -f $P/artisan ]]; then
    read -rp "Domain or server IP: " HOST; [[ $HOST =~ ^[A-Za-z0-9.-]+$ ]] || die "Invalid host."
    read -rp "Admin email: " MAIL
    step "Packages"
    apt-get update
    apt-get install -y software-properties-common curl ca-certificates gnupg
    [[ $VERSION_ID == 22.04 ]] && { add-apt-repository -y ppa:ondrej/php; apt-get update; }
    apt-get install -y php8.3-{cli,gd,mysql,mbstring,bcmath,xml,fpm,curl,zip,intl} mariadb-server nginx redis-server tar unzip zip git cron
    curl -sS https://getcomposer.org/installer | php -- --install-dir=/usr/local/bin --filename=composer
    systemctl enable --now mariadb redis-server php8.3-fpm nginx cron

    step "Panel files"
    mkdir -p $P; cd $P
    curl -fL https://github.com/pterodactyl/panel/releases/latest/download/panel.tar.gz | tar xz
    chmod -R 755 storage bootstrap/cache; cp .env.example .env
    PASS=$(openssl rand -hex 24)
    mysql -e "CREATE DATABASE IF NOT EXISTS panel; CREATE USER IF NOT EXISTS 'pterodactyl'@'127.0.0.1' IDENTIFIED BY '$PASS'; ALTER USER 'pterodactyl'@'127.0.0.1' IDENTIFIED BY '$PASS'; GRANT ALL ON panel.* TO 'pterodactyl'@'127.0.0.1';"
    composer install --no-dev --optimize-autoloader --no-interaction
    php artisan key:generate --force
    php artisan p:environment:setup -n --author="$MAIL" --url="http://$HOST" --timezone=UTC --cache=redis --session=redis --queue=redis --redis-host=127.0.0.1 --redis-pass=null --redis-port=6379 --settings-ui=true
    php artisan p:environment:database -n --host=127.0.0.1 --port=3306 --database=panel --username=pterodactyl --password="$PASS"
    php artisan migrate --seed --force
    step "Create your admin account"; php artisan p:user:make
    chown -R www-data:www-data $P

    step "Web server and queue"
    echo "* * * * * www-data php $P/artisan schedule:run >> /dev/null 2>&1" > /etc/cron.d/pterodactyl
    cat > /etc/systemd/system/pteroq.service <<UNIT
[Unit]
Description=Pterodactyl Queue Worker
After=redis-server.service
[Service]
User=www-data
Group=www-data
Restart=always
ExecStart=/usr/bin/php $P/artisan queue:work --queue=high,standard,low --sleep=3 --tries=3
[Install]
WantedBy=multi-user.target
UNIT
    cat > /etc/nginx/sites-available/pterodactyl.conf <<NGINX
server {
    listen 80;
    server_name $HOST;
    root $P/public;
    index index.php;
    client_max_body_size 100m;
    location / { try_files \$uri \$uri/ /index.php?\$query_string; }
    location ~ \.php\$ {
        include snippets/fastcgi-php.conf;
        fastcgi_pass unix:/run/php/php8.3-fpm.sock;
        fastcgi_param PHP_VALUE "upload_max_filesize=100M \n post_max_size=100M";
    }
    location ~ /\.ht { deny all; }
}
NGINX
    ln -sf /etc/nginx/sites-available/pterodactyl.conf /etc/nginx/sites-enabled/
    systemctl daemon-reload; systemctl enable --now pteroq; nginx -t; systemctl reload nginx
else
    echo "Existing panel found at $P; adding Blueprint only."
    read -rp "Back up your panel and database first. Continue? [y/N] " a; [[ $a == [yY] ]] || exit 0
fi

cd $P
if [[ ! -f blueprint.sh ]]; then
    step "Blueprint"
    apt-get install -y curl ca-certificates gnupg zip unzip git
    curl -fsSL https://deb.nodesource.com/setup_22.x | bash -
    apt-get install -y nodejs; npm i -g yarn; yarn install
    curl -fL https://github.com/BlueprintFramework/framework/releases/latest/download/release.zip -o release.zip
    unzip -o release.zip
    printf 'WEBUSER="www-data";\nOWNERSHIP="www-data:www-data";\nUSERSHELL="/bin/bash";\n' > .blueprintrc
    chmod +x blueprint.sh; bash blueprint.sh
fi

FAILED=()
for f in "$SRC"/blueprints/*.blueprint; do
    n=$(basename "$f" .blueprint)
    read -rp "Install extension '$n'? [Y/n] " a; [[ $a == [nN] ]] && continue
    cp "$f" $P/
    blueprint -install "$n" || FAILED+=("$n")
done
chown -R www-data:www-data $P
step "Done"
(( ${#FAILED[@]} )) && echo "These failed, usually a version mismatch: ${FAILED[*]}"
echo "Panel is in $P. For HTTPS use certbot. Wings (the game node) is installed separately."
