#!/usr/bin/env bash
# ============================================================
#  Смена токена Telegram-бота без потери вебхука.
#  Запуск из корня репозитория:  bash tools/rotate-bot-token.sh
#
#  1) спрашивает старый токен и запоминает текущий URL вебхука
#  2) ждёт, пока ты отзовёшь токен в @BotFather, и спрашивает новый
#  3) ставит вебхук на новый токен
#  4) кладёт в буфер обмена SQL для Supabase (private.secrets)
#  Токены вводятся скрыто и никуда не сохраняются.
# ============================================================
set -euo pipefail

TG_API="${TG_API:-https://api.telegram.org}"
cd "$(dirname "$0")/.."

api() { local tok="$1" method="$2"; shift 2
        curl -sS --max-time 20 -G "$TG_API/bot$tok/$method" "$@"; }
field() { python3 -c 'import json,sys
d=json.load(sys.stdin); v=d
for k in sys.argv[1].split("."): v=(v or {}).get(k) if isinstance(v,dict) else None
print("" if v is None else v)' "$1"; }

echo "Шаг 1 из 3. СТАРЫЙ токен бота (ввод скрыт)."
echo "  Где взять: @BotFather → /mybots → твой бот → API Token"
echo "  или строка bot_token в старой версии supabase/migration-security.sql на GitHub."
read -rsp "Старый токен: " OLD; echo
info=$(api "$OLD" getWebhookInfo)
if [ "$(printf '%s' "$info" | field ok)" != "True" ]; then
  echo "Telegram не принял старый токен: $(printf '%s' "$info" | field description)"
  echo "Если ты его уже отозвал — не страшно, поставим вебхук на адрес по умолчанию."
  OLD=""
fi

URL=""
[ -n "$OLD" ] && URL=$(printf '%s' "$info" | field result.url)
if [ -n "$URL" ]; then
  echo "Текущий вебхук: $URL"
  err=$(printf '%s' "$info" | field result.last_error_message)
  [ -n "$err" ] && echo "  (последняя ошибка Telegram: $err — это нормально, пока Supabase на паузе)"
else
  SB_URL=$(sed -n 's/.*SUPABASE_URL: *"\([^"]*\)".*/\1/p' js/config.js)
  SB_KEY=$(sed -n 's/.*SUPABASE_ANON_KEY: *"\([^"]*\)".*/\1/p' js/config.js)
  URL="$SB_URL/rest/v1/rpc/tg_webhook?apikey=$SB_KEY"
  echo "Вебхук не найден, возьму адрес по умолчанию из js/config.js:"
  echo "  $URL"
fi

echo
echo "Шаг 2 из 3. Открой @BotFather → /mybots → бот → API Token → Revoke current token."
echo "  Скопируй НОВЫЙ токен, который он выдаст."
read -rsp "Новый токен: " NEW; echo
if [ -z "$NEW" ] || [ "$NEW" = "$OLD" ]; then
  echo "Новый токен пустой или совпадает со старым — сначала отзови токен в @BotFather."; exit 1
fi
me=$(api "$NEW" getMe)
[ "$(printf '%s' "$me" | field ok)" = "True" ] || { echo "Новый токен не работает: $(printf '%s' "$me" | field description)"; exit 1; }
echo "Бот: @$(printf '%s' "$me" | field result.username)"

res=$(api "$NEW" setWebhook --data-urlencode "url=$URL")
[ "$(printf '%s' "$res" | field ok)" = "True" ] || { echo "setWebhook не удался: $(printf '%s' "$res" | field description)"; exit 1; }
echo "Вебхук поставлен на новый токен: $(api "$NEW" getWebhookInfo | field result.url)"

echo
echo "Шаг 3 из 3. Обнови токен в базе (Supabase → SQL Editor → New query → Run):"
SQL="update private.secrets set v = '$NEW' where k = 'bot_token';"
if command -v pbcopy >/dev/null 2>&1; then
  printf '%s' "$SQL" | pbcopy
  echo "  SQL уже в буфере обмена — просто вставь его (Cmd+V) и нажми Run."
else
  echo "  $SQL"
fi
echo "Готово. Старый токен больше не действует."
