---
sidebar_position: 4
title: XDRIVE – трафик через облачный диск
---

**XDRIVE** – транспорт Xray-core, который передаёт трафик VLESS через папку в облачном хранилище: Яндекс Диск, S3 (Yandex Object Storage, VK Cloud и др.), Google Drive и любой сервис с REST/WebDAV API. Клиент и нода обмениваются небольшими файлами-сегментами в общей папке. Клиент обращается **только к API хранилища**, до IP ноды его трафик не доходит. Поэтому XDRIVE работает там, где открыт только «белый список» сервисов.

<!-- truncate -->

:::warning Это не XHTTP

XDRIVE – отдельный транспорт: `"network": "xdrive"` и блок `xdriveSettings`. Режима «через диск» у XHTTP нет. Общий у них только формат блока `xmux`.

:::

:::info Поддержка в панели

Официальная сборка Remnawave пока отклоняет профили с `xdrive` («Invalid network type»). Поддержка XDRIVE есть в сборке из форка `shashachkaaa/RemnawaveBackend` (версии `*-xdrive.*`). Установка на новый сервер и переход с официальной сборки описаны в [шаге 1](#step-1).

:::

## Требования и ограничения {#limits}

| Что                    | Как                                                                                                                                                    |
| ---------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------ |
| Xray-core              | **26.11.9** или новее, и на ноде, и у клиентов. Лучше одна и та же версия: транспорт активно меняется.                                                 |
| Протокол               | Только **VLESS**.                                                                                                                                      |
| Шифрование             | Обязательно **VLESS Encryption**: в инбаунде указывается `decryption`, `encryption` для клиентов панель вычисляет сама.                                |
| `flow`                 | Не поддерживается. Панель не добавит его для XDRIVE.                                                                                                   |
| Mux                    | Обязателен на клиенте. Панель включает его сама.                                                                                                       |
| `security`             | `none` или `tls`. **REALITY нельзя.**                                                                                                                  |
| Порт                   | Один порт и никаких диапазонов. Нода на этом порту ничего не слушает: порт – просто метка.                                                             |
| Подписки               | **XRAY_JSON** и ссылки `vless://…?type=xdrive&xdrive=…` (формат Hiddify). В Clash, Mihomo, Stash и sing-box XDRIVE нет, такие хосты панель пропускает. |
| Одна папка – одна нода | Если две ноды слушают одну папку, они перехватывают сессии друг у друга. Для каждой ноды нужен свой инбаунд со своей папкой.                           |

:::danger Ключи от хранилища получит каждый пользователь

Клиент и нода работают с одной папкой, поэтому ключи доступа к хранилищу попадают в подписку каждого пользователя. Любой подписчик может читать, удалять и засорять файлы в этом хранилище.

- Заведите **отдельный аккаунт или бакет** только под XDRIVE и не храните там ничего ценного.
- По возможности выдавайте клиентам **отдельные ключи**, а не серверные, через [маппер хоста](#client-secrets). Тогда утёкший ключ можно отозвать, не трогая ноду.

:::

## Скорость и задержка {#speed}

XDRIVE медленный по устройству. Каждая порция данных – это файл: одна сторона загружает его в хранилище, другая находит его, опрашивая список файлов, скачивает и удаляет. Поэтому задержка складывается из нескольких запросов к API хранилища в каждую сторону.

| Хранилище    | Что известно                                                                                                                                                                                                                                                                                                                       |
| ------------ | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Яндекс Диск  | По замерам в [Xray-core#7188](https://github.com/XTLS/Xray-core/pull/7188): любой запрос к API около 0,4 с, загрузка одного сегмента 1,4–2,6 с (два запроса), чтение 0,7–0,8 с. HTTPS-страница открывалась за 11–33 с, скорость от 15 до 66 КБ/с. В логе реального клиента первый ответ пришёл через 15 с, дальше 4–6 с на запрос. |
| S3           | Одна операция – один запрос к одному адресу. В [Xray-core#7231](https://github.com/XTLS/Xray-core/pull/7231) сообщали до 40 Мбит/с через Yandex Object Storage и 5–9 Мбит/с через VK Cloud.                                                                                                                                        |
| Google Drive | Для него в Xray есть отдельный режим передачи («слоты») с более частым опросом. Замеров в обсуждениях нет.                                                                                                                                                                                                                         |

Автор Xray так и пишет: пока транспорт глубоко не оптимизирован, он слишком медленный, а задержка может доходить до десяти секунд ([Xray-core#5645](https://github.com/XTLS/Xray-core/pull/5645), [#7188](https://github.com/XTLS/Xray-core/pull/7188)). При задержке в 5–15 с мессенджеры работают, а сайты открываются по полминуты или не открываются вовсе. Видео, звонки и игры не работают. Считайте XDRIVE запасным каналом на случай «белых списков», а не основным.

Как сделать быстрее:

1. **Берите S3, а не Яндекс Диск,** если S3-хранилище доступно в вашей сети. Через Яндекс Диск каждая загрузка – это два запроса, и второй уходит на новый адрес (`uploader….disk.yandex.net`) с новым TLS-соединением.
2. **Включите FakeDNS для XDRIVE-хоста** (см. ниже). Без него телефон сначала ждёт ответа DNS через XDRIVE, а это 5–15 с, и часто не дожидается.
3. **Не уменьшайте** `pollIntervalMs` и `flushIntervalMs` ниже значений по умолчанию. Запросов к API станет больше. Если хранилище ответит `429`, Xray будет ждать перед повтором, до 8 с за раз.

### FakeDNS для XDRIVE-хоста {#fakedns}

Обычно телефон отправляет DNS-запрос через туннель и ждёт ответа. Через XDRIVE это ещё один полный круг через хранилище. С FakeDNS Xray на телефоне отвечает на DNS сразу, подставляя адрес из служебного диапазона, а настоящий домен уходит на ноду вместе с самим соединением. Так экономится одна задержка XDRIVE на каждый новый домен, и пропадают ошибки DNS по таймауту.

У хоста можно задать свой шаблон XRAY_JSON, тогда общий шаблон для остальных хостов останется как есть:

1. В разделе шаблонов подписки создайте шаблон типа **XRAY_JSON**, например `xdrive-fakedns`, с содержимым ниже.
2. В настройках XDRIVE-хоста выберите этот шаблон в поле шаблона Xray JSON.

```json title="Шаблон XRAY_JSON с FakeDNS"
{
  "dns": {
    "servers": ["fakedns"],
    "queryStrategy": "UseIPv4"
  },
  "fakedns": [{ "ipPool": "198.18.0.0/15", "poolSize": 65535 }],
  "inbounds": [
    {
      "tag": "socks",
      "port": 10808,
      "listen": "127.0.0.1",
      "protocol": "socks",
      "settings": { "udp": true, "auth": "noauth" },
      "sniffing": {
        "enabled": true,
        "routeOnly": false,
        "destOverride": ["fakedns", "http", "tls", "quic"]
      }
    },
    {
      "tag": "http",
      "port": 10809,
      "listen": "127.0.0.1",
      "protocol": "http",
      "settings": { "allowTransparent": false },
      "sniffing": {
        "enabled": true,
        "routeOnly": false,
        "destOverride": ["fakedns", "http", "tls", "quic"]
      }
    }
  ],
  "outbounds": [
    { "tag": "direct", "protocol": "freedom" },
    { "tag": "block", "protocol": "blackhole" },
    { "tag": "dns-out", "protocol": "dns" }
  ],
  "routing": {
    "domainStrategy": "AsIs",
    "rules": [
      { "type": "field", "port": "53", "outboundTag": "dns-out" },
      { "type": "field", "protocol": ["bittorrent"], "outboundTag": "direct" }
    ]
  }
}
```

- Панель сама поставит outbound XDRIVE первым в `outbounds`, поэтому весь трафик, кроме DNS и торрентов, пойдёт через него.
- Все DNS-запросы на порт 53 перехватывает правило `dns-out`, и на них отвечает FakeDNS.
- После переключения с этого профиля на обычный приложения какое-то время могут ходить на адреса `198.18.x.x`. Если что-то не открывается, переподключите VPN или перезапустите приложение.
- Шаблон собран по стандартной схеме FakeDNS из документации Xray. С живым XDRIVE он не проверялся, поэтому сначала включите его для тестового пользователя.

## Шаг 1. Панель с поддержкой XDRIVE {#step-1}

Образ панели собирается в GitHub Actions форка и публикуется как `ghcr.io/shashachkaaa/remnawave-backend`.

| Тег               | Что это                                                                                               |
| ----------------- | ----------------------------------------------------------------------------------------------------- |
| `latest`          | Последняя сборка из `main`.                                                                           |
| `3.4.11-xdrive.2` | Конкретная версия: `<версия основного Remnawave>-xdrive.<номер нашей сборки>`. Она же видна в панели. |
| `sha-<коммит>`    | Сборка конкретного коммита.                                                                           |

Чтобы пересобрать образ, откройте в форке **Actions → Build Fork Image (GHCR) → Run workflow**, ветка `main`. Для панели на ARM выберите `linux/arm64`. При пуше в `main` образ пересобирается сам. Теги `latest` и версии ставит только сборка из `main`. Сборка из другой ветки получает теги `<ветка>` и `sha-<коммит>`, поэтому серверы на `latest` её не получат.

:::tip Доступ к образу

Образ `ghcr.io/shashachkaaa/remnawave-backend` публичный, `docker login` не нужен. Если в другом форке `docker compose pull` отвечает `denied` или `unauthorized`, пакет приватный. Сделайте его публичным: **профиль GitHub → Packages → remnawave-backend → Package settings → Change visibility → Public**. Либо выполните на сервере `docker login ghcr.io -u <логин GitHub>` с токеном, у которого есть право `read:packages`.

:::

### Новый сервер {#new-server}

Шаги те же, что в [официальной установке](/install/remnawave-panel), но файлы берутся из форка: в его `docker-compose-prod.yml` уже прописан образ с XDRIVE.

1. Установите Docker:

```bash
sudo curl -fsSL https://get.docker.com | sh
```

2. Скачайте `docker-compose.yml` и `.env`:

```bash title="Файлы панели из форка"
mkdir -p /opt/remnawave && cd /opt/remnawave
curl -o docker-compose.yml https://raw.githubusercontent.com/shashachkaaa/RemnawaveBackend/refs/heads/main/docker-compose-prod.yml
curl -o .env https://raw.githubusercontent.com/shashachkaaa/RemnawaveBackend/refs/heads/main/.env.sample
```

3. Сгенерируйте секреты и пароль Postgres:

```bash title="Секреты"
sed -i "s/^APP_SECRET=.*/APP_SECRET=$(openssl rand -hex 64)/" .env
sed -i "s/^METRICS_PASS=.*/METRICS_PASS=$(openssl rand -hex 64)/" .env
sed -i "s/^WEBHOOK_SECRET_HEADER=.*/WEBHOOK_SECRET_HEADER=$(openssl rand -hex 64)/" .env
pw=$(openssl rand -hex 24) && sed -i "s/^POSTGRES_PASSWORD=.*/POSTGRES_PASSWORD=$pw/" .env && sed -i "s|^\(DATABASE_URL=\"postgresql://postgres:\)[^\@]*\(@.*\)|\1$pw\2|" .env
```

4. Укажите домены панели в `.env`: `nano .env`.
   - `FRONT_END_DOMAIN=panel.example.com`
   - `SUB_PUBLIC_DOMAIN=panel.example.com/api/sub`

5. Запустите контейнеры:

```bash
docker compose up -d && docker compose logs -f -t
```

6. Настройте обратный прокси по [официальной инструкции](/install/reverse-proxies/). Панель слушает только `127.0.0.1:3000`, наружу её открывает прокси.

7. Откройте `https://panel.example.com` и создайте администратора. В разделе с информацией о панели должна отображаться версия `3.4.11-xdrive.2` или новее.

8. Установите ноду по [официальной инструкции](/install/remnawave-node): образ ноды стандартный, `remnawave/node:latest`. Затем проверьте версию Xray на ноде ([шаг 2](#step-2)).

### Уже установленная панель {#existing-panel}

Меняется только образ. База данных, `.env`, ноды и пользователи остаются как есть: миграций БД в этой сборке нет.

```bash title="Переход на сборку с XDRIVE"
cd /opt/remnawave
cp docker-compose.yml docker-compose.yml.bak
sed -i 's#image: remnawave/backend:.*#image: ghcr.io/shashachkaaa/remnawave-backend:latest#' docker-compose.yml
docker compose pull && docker compose down && docker compose up -d && docker compose logs -f -t
```

### Сборка прямо на сервере (без GHCR) {#local-build}

```bash title="Локальная сборка образа"
git clone -b main https://github.com/shashachkaaa/RemnawaveBackend.git /opt/remnawave-src
cd /opt/remnawave-src && docker build -t remnawave-backend:xdrive .

cd /opt/remnawave
sed -i 's#image: .*remnawave[/-]backend:.*#image: remnawave-backend:xdrive#' docker-compose.yml
docker compose down && docker compose up -d && docker compose logs -f -t
```

Сборка занимает заметное время и память. На слабом сервере удобнее образ из GHCR.

### Обновления и откат {#updates}

Панель проверяет обновления в форке, а не в официальном Remnawave. Раз в сутки она сравнивает свою версию с последним [релизом форка](https://github.com/shashachkaaa/RemnawaveBackend/releases). Если релиз новее, номер версии в панели подсвечивается, а в окне **Build Info** появляется карточка **Update available** со ссылкой на этот релиз.

:::warning Панели на `3.4.11-xdrive.1`

Сборка `3.4.11-xdrive.1` ещё сверяется с официальным Remnawave. Она показывает **Update available** и ведёт в Telegram-канал Remnawave, потому что по правилам версий `3.4.11-xdrive.1` младше `3.4.11`. На официальный образ не переходите: в нём нет XDRIVE. Обновитесь командой ниже до `3.4.11-xdrive.2` или новее, и проверка переключится на форк.

:::

- **Обновить панель.** На сервере:

  ```bash
  cd /opt/remnawave && docker compose pull && docker compose down && docker compose up -d
  ```

- **Выпустить обновление** (для владельца форка). Поднимите `version` в `package.json` и `package-lock.json`, например до `3.4.11-xdrive.3`, и влейте изменения в `main`. Workflow соберёт образ и после этого опубликует релиз `3.4.11-xdrive.3`. Панели увидят его в течение суток. Если версию не поднять, образ `latest` всё равно пересоберётся, но релиза не будет, и панели об обновлении не узнают.
- **Перейти на новую версию Remnawave.** Влейте свежий `remnawave/backend` в форк и поставьте версию `<новая версия>-xdrive.1`, например `3.4.12-xdrive.1`. Интерфейс попадёт в образ из релиза `remnawave/frontend` той же версии (`3.4.12`). Сами панели о выходе официальных версий больше не сообщают, следить за ними нужно владельцу форка.
- **Откат.** Верните `image: remnawave/backend:3` или восстановите `docker-compose.yml.bak` и выполните `docker compose pull && docker compose up -d`. Профили с `xdrive` официальная сборка снова начнёт отклонять, поэтому сначала уберите такие инбаунды.

## Шаг 2. Обновите Xray-core на ноде {#step-2}

Версия Xray видна в карточке ноды: **Nodes → Management**, в центре карточки. Нужна **26.11.9** или новее.

Сначала просто обновите ноду:

```bash
cd /opt/remnanode && docker compose pull && docker compose down && docker compose up -d
```

Если версия всё ещё ниже, подложите в контейнер свой бинарник Xray:

```bash title="Свой бинарник Xray для ноды"
cd /opt/remnanode
# путь к xray внутри контейнера (обычно /usr/local/bin/xray)
docker exec remnanode sh -c 'command -v xray && xray version | head -1'

mkdir -p xray-core && cd xray-core
# для ARM: Xray-linux-arm64-v8a.zip
curl -L -o xray.zip https://github.com/XTLS/Xray-core/releases/download/v26.11.9/Xray-linux-64.zip
unzip -o xray.zip xray && chmod +x xray && rm xray.zip
```

Подключите его в `docker-compose.yml` ноды. Путь справа – тот, что вывела команда `command -v xray`:

```yaml
services:
  remnanode:
    # ...
    volumes:
      - './xray-core/xray:/usr/local/bin/xray'
```

```bash
docker compose down && docker compose up -d
```

## Шаг 3. Подготовьте хранилище {#step-3}

Выберите **один** вариант. Для каждого ниже приведён готовый блок `xdriveSettings`.

### Яндекс Диск (REST API) {#yandex-disk}

:::warning Яндекс Диск – самый медленный вариант

Через Яндекс Диск ответ приходит через **5–15 секунд**. Если доступно S3 (Yandex Object Storage, VK Cloud), начните с него. Подробнее в разделе [«Скорость и задержка»](#speed).

:::

Яндекс Диск подключается через REST API с OAuth-токеном. WebDAV (`webdav.yandex.ru`) не подходит: по проверке разработчиков Xray он отвечает `402` и на бесплатных аккаунтах, и на Яндекс Плюс ([Xray-core#7188](https://github.com/XTLS/Xray-core/pull/7188)).

1. Заведите **отдельный** аккаунт Яндекса под XDRIVE.
2. Под этим аккаунтом зарегистрируйте приложение на [oauth.yandex.ru](https://oauth.yandex.ru/client/new):
   - платформа **Веб-сервисы**, Redirect URI `https://oauth.yandex.ru/verification_code`;
   - доступ **Яндекс Диск REST API → «Доступ к папке приложения на Диске»** (`cloud_api:disk.app_folder`).

   С таким доступом токен открывает только папку приложения, а не весь Диск. Это важно: токен получит каждый пользователь подписки.

3. Получите токен: откройте `https://oauth.yandex.ru/authorize?response_type=token&client_id=ID_ПРИЛОЖЕНИЯ`, разрешите доступ и скопируйте токен.
4. Создайте папку для ноды. Для каждой ноды нужна своя папка.

   ```bash
   curl -X PUT -H "Authorization: OAuth ВАШ_ТОКЕН" \
     "https://cloud-api.yandex.net/v1/disk/resources?path=app:/xdrive-node1"
   ```

   Ответ `201` – папка создана, `409` – она уже есть.

Шаблон ниже взят из [Xray-core#7188](https://github.com/XTLS/Xray-core/pull/7188). В нём одна замена: `disk:/` → `app:/`, под доступ к папке приложения.

```json title="xdriveSettings – Яндекс Диск"
"xdriveSettings": {
    "service": "template",
    "remoteFolder": "xdrive-node1",
    "secrets": ["OAUTH_ТОКЕН"],
    "template": {
        "flatten": true,
        "auth": { "type": "static", "header": { "Authorization": "OAuth {secret0}" } },
        "put": {
            "url": "https://cloud-api.yandex.net/v1/disk/resources/upload?path=app:/{folder}/{name}&overwrite=true",
            "hrefPath": "href",
            "hrefMethod": "PUT"
        },
        "get": {
            "url": "https://cloud-api.yandex.net/v1/disk/resources/download?path=app:/{folder}/{name}",
            "hrefPath": "href"
        },
        "delete": {
            "method": "DELETE",
            "url": "https://cloud-api.yandex.net/v1/disk/resources?path=app:/{folder}/{name}&permanently=true"
        },
        "list": {
            "url": "https://cloud-api.yandex.net/v1/disk/resources?path=app:/{folder}&limit=10000&fields=_embedded.items.name",
            "namesRegex": "\"name\":\"([^\"]+)\""
        },
        "retry": { "status": [423, 429, 500, 502, 503, 504] }
    }
}
```

- `{secret0}`, `{folder}` и `{name}` – подстановки Xray, их нужно оставить как есть.
- Если приложению выдан доступ ко всему Диску (`cloud_api:disk.read` и `cloud_api:disk.write`), замените `app:/` на `disk:/` во всех адресах шаблона и в команде создания папки.
- Код `423` в `retry` оставьте. Без него Xray не повторяет запрос, когда Яндекс временно блокирует файл, и сессия обрывается.
- У токена есть срок жизни. Если в логах ноды появится `answered 401`, выпустите новый токен тем же способом.

### S3: Yandex Object Storage, VK Cloud и другие {#s3}

1. **Yandex Cloud:** в консоли откройте **Object Storage → Создать бакет** с приватным доступом. Создайте сервисный аккаунт с ролью `storage.editor` и выпустите ему **статический ключ доступа**: идентификатор ключа и секрет.
2. Префикс внутри бакета (`remoteFolder`) задайте свой для каждой ноды.

```json title="xdriveSettings – Yandex Object Storage"
"xdriveSettings": {
    "service": "s3",
    "remoteFolder": "node1",
    "secrets": ["ИДЕНТИФИКАТОР_КЛЮЧА", "СЕКРЕТНЫЙ_КЛЮЧ"],
    "s3": {
        "endpoint": "https://storage.yandexcloud.net",
        "region": "ru-central1",
        "bucket": "my-xdrive-bucket"
    }
}
```

Для других S3-хранилищ поменяйте `endpoint`, `region` и `bucket`. Например, для VK Cloud: `https://hb.ru-msk.vkcloud-s3.ru` и регион `ru-msk`. Поле `pathStyle` по умолчанию `true`. Ставьте `false`, только если хранилище требует адресацию вида `bucket.endpoint`.

### Google Drive {#google-drive}

1. В [Google Cloud Console](https://console.cloud.google.com/) создайте проект и включите **Google Drive API**.
2. **OAuth consent screen:** тип External, добавьте свой аккаунт в тестовые пользователи. Пока приложение в статусе **Testing**, refresh token живёт **7 дней**. Чтобы токен не истекал, переведите приложение в **In production**: для себя оно работает и без проверки Google.
3. **Credentials → Create credentials → OAuth client ID**, тип **Web application**. В Authorized redirect URIs добавьте `https://developers.google.com/oauthplayground`.
4. Откройте [OAuth 2.0 Playground](https://developers.google.com/oauthplayground). В настройках (шестерёнка) включите **Use your own OAuth credentials** и введите Client ID и Client Secret. Выберите scope `https://www.googleapis.com/auth/drive`, нажмите **Authorize APIs**, затем **Exchange authorization code for tokens** и скопируйте `refresh_token`.
5. Создайте на Диске папку. Её ID – последняя часть ссылки: `drive.google.com/drive/folders/ID_ПАПКИ`.

```json title="xdriveSettings – Google Drive"
"xdriveSettings": {
    "service": "google-drive",
    "remoteFolder": "ID_ПАПКИ",
    "secrets": ["CLIENT_ID", "CLIENT_SECRET", "REFRESH_TOKEN"]
}
```

Секреты для Google Drive указываются строго в таком порядке.

## Шаг 4. Ключи VLESS Encryption {#step-4}

Сгенерируйте ключи на ноде:

```bash
docker exec remnanode xray vlessenc
```

Команда выведет пары `decryption` / `encryption`: на X25519 и на ML-KEM-768 (постквантовую). Возьмите значение **`decryption`** нужного варианта. Оно выглядит как `mlkem768x25519plus.native.600s.…`. Значение `encryption` для клиентов панель вычислит из него сама.

## Шаг 5. Инбаунд в профиле конфигурации {#step-5}

Откройте **Config Profiles** и добавьте инбаунд в профиль ноды. В `xdriveSettings` вставьте блок из шага 3.

```json title="Инбаунд XDRIVE"
{
  "tag": "XDRIVE_NODE1",
  "listen": "127.0.0.1",
  "port": 20001,
  "protocol": "vless",
  "settings": {
    "clients": [],
    "decryption": "mlkem768x25519plus.native.600s.ВАШ_КЛЮЧ_ИЗ_ШАГА_4"
  },
  "streamSettings": {
    "network": "xdrive",
    "security": "none",
    "xdriveSettings": {
      "service": "template",
      "remoteFolder": "xdrive-node1",
      "secrets": ["OAUTH_ТОКЕН"],
      "template": { "...": "шаблон из шага 3" }
    }
  }
}
```

- `port` – любой свободный и уникальный. Нода на нём **ничего не слушает**, открывать порты в файрволе не нужно. Ноде нужен только **исходящий** доступ к API хранилища.
- `clients` оставьте пустым: пользователей панель добавит сама.
- `flow` не указывайте.
- **Несколько нод.** Сделайте по инбаунду на каждую ноду с **разными** `tag` и `remoteFolder`. В настройках каждой ноды включите только её инбаунд.

Если панель отклоняет профиль, текст ошибки подскажет причину. Например: `needs VLESS "decryption"`, `can only be used by VLESS`, `doesn't support VLESS "flow"`, `can only listen on one port`, `service is required`.

:::tip Подсветка в редакторе

Редактор профиля может подчёркивать `"xdrive"`: в его JSON-схеме подсказок этого транспорта пока нет. Это предупреждение схемы, сам Xray-валидатор панели XDRIVE понимает.

:::

## Шаг 6. Хост {#step-6}

Откройте **Hosts → Create** и выберите инбаунд `XDRIVE_NODE1`.

- **Address / Port** – любые, например домен ноды и `443`. Для XDRIVE клиент никуда по этому адресу не подключается: Xray использует только хранилище.
- **SNI** оставьте пустым. Иначе TLS-запросы к API хранилища уйдут с чужим именем.
- **Mux** включится автоматически. При желании в настройках Mux хоста можно задать `concurrency`.
- **Security layer.** Оставьте `Default`. Чтобы клиенты ходили к хранилищу через uTLS с нужным fingerprint или по HTTP/3 (ALPN `h3`), выберите `TLS` и задайте Fingerprint или ALPN. Инбаунд при этом можно оставить с `security: none`.

### Отдельные ключи для клиентов {#client-secrets}

В **маппере** хоста (раздел для XRAY_JSON) замените секреты, которые уйдут клиентам:

```json title="Маппер хоста – XRAY_JSON"
[
  {
    "op": "set",
    "to": "streamSettings.xdriveSettings.secrets",
    "value": ["ТОКЕН_ДЛЯ_КЛИЕНТОВ"]
  }
]
```

- **Яндекс Диск:** у каждого OAuth-приложения своя папка приложения, поэтому с доступом `app_folder` отдельный токен для клиентов не сделать. Если он нужен, дайте двум приложениям доступ ко всему Диску (`cloud_api:disk.read` и `cloud_api:disk.write`, адреса с `disk:/`) и выпустите клиентам токен второго. Если он утёк, удалите второе приложение: нода продолжит работать на своём токене.
- **S3:** выпустите второй статический ключ на тот же бакет.
- **Google Drive:** заведите второй OAuth-клиент в том же проекте и получите для него свой refresh token.

Для ссылок (Base64) весь `xdriveSettings` лежит в параметре `xdrive` одной JSON-строкой. Его можно целиком заменить операцией `set` в маппере Base64.

## Шаг 7. Клиенты {#step-7}

Клиенту нужен **Xray-core 26.11.9+** и один из форматов:

- **XRAY_JSON** – полный JSON-конфиг Xray. Панель отдаёт готовый outbound: `"network": "xdrive"`, `xdriveSettings`, `encryption`, `"mux": {"enabled": true}`.
- **Ссылка** `vless://…?type=xdrive&xdrive=<JSON>&encryption=…` – формат hiddify-core. Mux клиент должен включить сам: ссылка его не передаёт.

Проверить конфиг можно на компьютере: скачайте Xray 26.11.9, сохраните один конфиг из XRAY_JSON-подписки в `config.json` и выполните `xray run -c config.json`. Затем проверьте прокси на `socks5://127.0.0.1:10808` или на тех inbounds, что заданы в вашем шаблоне.

## Тонкая настройка {#tuning}

Все поля необязательны. `0` или отсутствие поля означает значение по умолчанию; для Google Drive у Xray свои значения по умолчанию.

| Поле                                   | Что задаёт                                                                                           |
| -------------------------------------- | ---------------------------------------------------------------------------------------------------- |
| `segmentBytes`                         | Размер сегмента-файла.                                                                               |
| `flushIntervalMs`                      | Как часто отправлять накопленные данные.                                                             |
| `pollIntervalMs` / `maxPollIntervalMs` | Минимальный и максимальный интервал опроса папки.                                                    |
| `concurrency`                          | Сколько запросов к хранилищу выполняется параллельно.                                                |
| `sessionTtlSeconds`                    | Сколько живёт неактивная сессия.                                                                     |
| `eagerWindowMs`                        | Окно быстрого опроса после последних данных.                                                         |
| `holeTimeoutMs`                        | Сколько ждать пропавший сегмент перед ошибкой.                                                       |
| `xmux`                                 | Переиспользование соединений к API, формат как у XHTTP (`maxConnections`, `hMaxReusableSecs` и др.). |

Меняйте эти поля одинаково на сервере и у клиента. Панель передаёт клиентам `xdriveSettings` из инбаунда как есть, поэтому достаточно поменять их в профиле.

## Неполадки {#troubleshooting}

| Симптом                                                                  | Причина                                                                                                                                                                                               |
| ------------------------------------------------------------------------ | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `Invalid network type "xdrive"` при сохранении профиля                   | Панель на официальном образе. См. [шаг 1](#step-1).                                                                                                                                                   |
| Нода не стартует: `unknown transport protocol: xdrive`                   | На ноде старый Xray. См. [шаг 2](#step-2).                                                                                                                                                            |
| `Google Drive needs 3 secrets…`, `S3 needs AccessKeyID…`                 | Неверные `secrets`: проверьте количество и порядок.                                                                                                                                                   |
| Клиент: `the xdrive transport needs "mux" enabled`                       | В клиентском конфиге выключен mux. Проверьте маппер хоста: не удаляет ли он `mux`.                                                                                                                    |
| Клиент: `needs VLESS "encryption"`                                       | В инбаунде нет `decryption`, или клиент взял ссылку без параметра `encryption`.                                                                                                                       |
| Подключается, но трафик не идёт                                          | Одну папку слушают две ноды, или у клиента и ноды разные `remoteFolder` или аккаунты.                                                                                                                 |
| Работает, но сайты открываются по 10–30 с или не открываются             | Обычная задержка XDRIVE, особенно на Яндекс Диске. См. [«Скорость и задержка»](#speed): S3 вместо Диска и FakeDNS.                                                                                    |
| В логе клиента `opened session`, но ответы приходят пачкой через 10–15 с | Так выглядит начало сессии на медленном хранилище. Нода находит сессию только при опросе папки. Сегменты читаются строго по порядку, поэтому один задержавшийся сегмент держит все следующие.         |
| Яндекс Диск: `answered 401`                                              | Токен истёк или отозван. Выпустите новый.                                                                                                                                                             |
| Яндекс Диск: `answered 409`                                              | Нет папки `remoteFolder`. Создайте её командой из [шага 3](#yandex-disk).                                                                                                                             |
| Яндекс Диск через WebDAV: `402`                                          | WebDAV Яндекс не даёт. Используйте REST-шаблон из [шага 3](#yandex-disk).                                                                                                                             |
| Пинг XDRIVE-профиля в клиенте показывает ошибку                          | Некоторые клиенты (например, Ward) при проверке пинга выключают mux, а без него Xray не запускает XDRIVE. Даже с mux пинг через XDRIVE обычно не укладывается в таймаут. Проверяйте само подключение. |
| В Clash, Mihomo или sing-box подписке нет сервера                        | Так и задумано: эти клиенты не поддерживают XDRIVE.                                                                                                                                                   |

Логи ноды: `docker compose -f /opt/remnanode/docker-compose.yml logs -f`.

## Ссылки

- [XTLS/Xray-core#5645 – XDRIVE transport](https://github.com/XTLS/Xray-core/pull/5645)
- [XTLS/Xray-core#7182 – обязательные Mux и VLESS Encryption](https://github.com/XTLS/Xray-core/pull/7182)
- [XTLS/Xray-core#7231 – S3](https://github.com/XTLS/Xray-core/pull/7231)
- [XTLS/Xray-core#7188 – двухшаговые шаблоны](https://github.com/XTLS/Xray-core/pull/7188)
- [Xray-core v26.11.9](https://github.com/XTLS/Xray-core/releases/tag/v26.11.9)
