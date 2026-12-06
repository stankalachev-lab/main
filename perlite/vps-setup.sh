#!/usr/bin/env bash
# Perlite: подключение сайта на VPS Hostinger к GitHub (stankalachev-lab/perlite-site).
# Запускать в hPanel → VPS → Browser terminal. Ничего не удаляет и не меняет файлы сайта.
# Шаги: 1) найти папку сайта  2) показать подозрительные файлы  3) создать .gitignore
#       4) первый коммит и push  5) создать SSH-ключ для автодеплоя и вывести значения секретов.
set -euo pipefail

DOMAIN="perlite.skalaconsult.com"
REPO="stankalachev-lab/perlite-site"

echo "== 1. Ищу папку сайта для $DOMAIN"
ROOT="${SITE_ROOT:-}"
if [ -z "$ROOT" ]; then
  CONF=$(grep -rlE "server_name[^;]*$DOMAIN|ServerName[[:space:]]+$DOMAIN" /etc/nginx /etc/apache2 /etc/httpd 2>/dev/null | head -1 || true)
  [ -n "$CONF" ] && ROOT=$(grep -hoE "^[[:space:]]*(root|DocumentRoot)[[:space:]]+[^;]+" "$CONF" | head -1 | awk '{print $2}' | tr -d '";')
fi
if [ -z "$ROOT" ] || [ ! -d "$ROOT" ]; then
  echo "Не нашёл автоматически. Запустите снова так: SITE_ROOT=/путь/к/сайту bash vps-setup.sh"
  echo "Подсказка, конфиги с доменом:"; grep -rl "$DOMAIN" /etc/nginx /etc/apache2 /etc/caddy 2>/dev/null || true
  exit 1
fi
echo "Конфиг: ${CONF:-задан вручную}"
echo "Папка сайта: $ROOT"
echo "Если бэкенд (auth/login) живёт в другой папке, проверьте proxy_pass в конфиге:"
[ -n "${CONF:-}" ] && grep -nE "proxy_pass|fastcgi_pass|alias" "$CONF" || true

cd "$ROOT"
echo; echo "== 2. Содержимое и подозрительные файлы (не должны попасть в GitHub)"
ls -la
find . -path ./.git -prune -o -type f \( -iname '.env*' -o -iname '*.db' -o -iname '*.sqlite*' \
  -o -iname '*secret*' -o -iname '*passw*' -o -iname '*.pem' -o -iname '*.key' -o -iname '*token*' \
  -o -iname 'users*.json' -o -iname '*.log' \) -print
echo "Файлы больше 20 МБ:"; find . -path ./.git -prune -o -type f -size +20M -print

echo; echo "== 3. .gitignore"
if [ ! -f .gitignore ]; then
cat > .gitignore <<'EOF'
# секреты и данные сервера: в GitHub не отправляются, автодеплой их не трогает
.env
.env.*
*.db
*.sqlite
*.sqlite3
*.pem
*.key
*.log
auth/sessions/
auth/data/
node_modules/
.DS_Store
EOF
echo "Создан .gitignore. Если в шаге 2 найдено что-то ещё секретное, допишите это в .gitignore сейчас:"
echo "  nano $ROOT/.gitignore   и затем снова запустите скрипт."
else
echo ".gitignore уже есть, оставляю как есть."
fi

read -r -p "Список в шаге 2 проверен, секреты в .gitignore? [y/N] " OK
[ "$OK" = "y" ] || { echo "Остановлено. Поправьте .gitignore и запустите снова."; exit 1; }

echo; echo "== 4. Первый коммит"
command -v git >/dev/null || { apt-get update -y && apt-get install -y git; }
[ -d .git ] || git init -q -b main
git config user.name  >/dev/null || git config user.name  "Perlite server"
git config user.email >/dev/null || git config user.email "server@$DOMAIN"
git add -A
echo "В коммит попадут (первые 60 строк):"; git status --short | head -60
echo "Всего файлов: $(git status --short | wc -l)"
read -r -p "Всё верно, коммитим и отправляем в GitHub? [y/N] " OK
[ "$OK" = "y" ] || { echo "Остановлено до коммита."; exit 1; }
git commit -q -m "Initial import from VPS ($DOMAIN)" || echo "Нечего коммитить, продолжаю."

echo "Нужен GitHub token (Fine-grained, только репозиторий perlite-site, Contents: Read and write)."
echo "Ввод скрыт, токен не сохраняется на диске."
read -r -s -p "Token: " GH_TOKEN; echo
for i in 1 2 3; do
  if git -c credential.helper= push "https://x-access-token:${GH_TOKEN}@github.com/${REPO}.git" main; then break; fi
  echo "Повтор $i через $((i*5)) с"; sleep $((i*5))
done
unset GH_TOKEN
git remote get-url origin >/dev/null 2>&1 || git remote add origin "https://github.com/${REPO}.git"

echo; echo "== 5. Ключ для автодеплоя из GitHub Actions"
KEY=~/.ssh/gh_deploy_perlite
mkdir -p ~/.ssh && chmod 700 ~/.ssh
[ -f "$KEY" ] || ssh-keygen -q -t ed25519 -f "$KEY" -N "" -C "github-actions-deploy-perlite"
grep -qF "$(cat "$KEY.pub")" ~/.ssh/authorized_keys 2>/dev/null || cat "$KEY.pub" >> ~/.ssh/authorized_keys
chmod 600 ~/.ssh/authorized_keys
IP=$(curl -s4 https://ifconfig.me || hostname -I | awk '{print $1}')

echo
echo "================ СЕКРЕТЫ ДЛЯ GITHUB ================"
echo "GitHub → $REPO → Settings → Secrets and variables → Actions → New repository secret"
echo
echo "DEPLOY_HOST        = $IP"
echo "DEPLOY_USER        = $(whoami)"
echo "DEPLOY_PATH        = ${ROOT%/}/"
echo "DEPLOY_KNOWN_HOSTS = (весь блок ниже)"
ssh-keyscan -t ed25519 127.0.0.1 2>/dev/null | sed "s/^127.0.0.1/$IP/"
echo
echo "DEPLOY_SSH_KEY     = (весь блок ниже, включая строки BEGIN/END)"
cat "$KEY"
echo "===================================================="
echo "Готово. Не пересылайте ключ в чат: вставьте его только в GitHub Secrets."
echo "После добавления секретов можно очистить экран: clear"
