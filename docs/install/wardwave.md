---
title: Новая установка Wardwave
sidebar_position: 1.5
---

Если у вас уже есть пользователи Remnawave, откройте [инструкцию по миграции](../migrate/remnawave.md). Для второй независимой панели используйте отдельный сервер. Стандартные конфигурации обеих панелей используют одинаковые имена контейнеров, сети и тома PostgreSQL.

После проверки панели можно [подключить RemnaDeck](https://github.com/shashachkaaa/WardwaveBackend/tree/main/integrations/remnadeck) для квот по группам нод, персональных лимитов скорости, банов и автоматизаций.

## Подготовьте сервер

Понадобятся Linux, Bash, Docker Engine с Compose v2, curl, OpenSSL, sed и права на запуск Docker и запись в `/opt`. Направьте DNS-запись `panel.example.com` на сервер. Замените этот домен своим во всех примерах. Для Caddy откройте TCP 80 и 443. Ограничьте доступ к панели своим IP до создания администратора, сохранив доступ для проверки сертификата.

```bash
docker info
docker compose version
docker pull ghcr.io/shashachkaaa/wardwave-backend:latest
```

Если загрузка образа не удалась, проверьте доступ к пакету GHCR и наличие опубликованного тега до установки.

## Запустите установщик

Скачайте [скрипт WardwaveBackend](https://github.com/shashachkaaa/WardwaveBackend/blob/main/install.sh) в пустой каталог и проверьте его содержимое перед запуском.

```bash
curl -fsSL https://raw.githubusercontent.com/shashachkaaa/WardwaveBackend/main/install.sh -o install.sh
cat install.sh
```

```bash
bash install.sh panel.example.com
```

Скрипт создаёт `/opt/wardwave/docker-compose.yml` и `.env`, генерирует секреты и запускает панель со встроенным интерфейсом, PostgreSQL и Valkey. Сохраните защищённую копию `.env`. Если загрузка прервалась после создания файлов, проверьте их и продолжите из каталога установки командами `docker compose pull` и `docker compose up -d`.

По умолчанию ссылки подписок используют `panel.example.com/api/sub`. Если уже настроили отдельную [страницу подписок](https://github.com/shashachkaaa/Wardwave-subscription-page), при первом запуске используйте вместо предыдущей команды `bash install.sh panel.example.com sub.example.com`. Второй аргумент задаёт публичный адрес без протокола и завершающего слеша. Саму страницу и её HTTPS нужно настроить отдельно.

## Подключите HTTPS и создайте администратора

```bash
cd /opt/wardwave
docker compose ps
docker compose logs --tail=100 remnawave
curl -fsS http://127.0.0.1:3001/health
```

Дождитесь статуса `healthy`. Для Caddy, установленного на самом сервере, добавьте блок в `/etc/caddy/Caddyfile` и перезагрузите конфигурацию.

```caddy
panel.example.com {
    reverse_proxy 127.0.0.1:3000
}
```

```bash
caddy validate --config /etc/caddy/Caddyfile && systemctl reload caddy
```

Для [Caddy в Docker](./reverse-proxies/caddy.md) используйте сеть `remnawave-network` и адрес `remnawave:3000`. Оставьте метрики, PostgreSQL и порт панели доступными только локально.

Откройте `https://panel.example.com`, зарегистрируйте первого администратора и проверьте повторный вход. Подключите [ноду](./remnawave-node.md), настройте профиль и хост, создайте тестового пользователя и проверьте его ссылку подписки в клиенте.
