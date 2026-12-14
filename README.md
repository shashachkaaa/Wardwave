<div align="center">
  <a href="docs/install/wardwave.md">
    <img src="https://cdn.docs.rw/logos/logo.svg" alt="Logo" width="160" height="160">
  </a>

  <h1 align="center">Wardwave</h1>

  <p align="center">
    Wardwave is a fork of Remnawave for managing proxy infrastructure built on Xray-core.
    <br />
    <p align="center">
    <a href="docs/install/wardwave.md">
        <img src="https://img.shields.io/badge/Get%20Started-%E2%86%92-0969da?style=for-the-badge&labelColor=0969da&color=0969da" alt="Get Started" width="200" height="auto">
    </a>
    </p>
    <a href="https://github.com/shashachkaaa/WardwaveBackend/releases">
      <img src="https://img.shields.io/github/v/release/shashachkaaa/WardwaveBackend?label=Latest%20release&style=social" alt="Latest release">
    </a>
    <a href="https://github.com/remnawave/panel/stargazers">
      <img src="https://img.shields.io/github/stars/remnawave?style=social" alt="Stars">
    </a>

  </p>
</div>

## Быстрая установка Wardwave

На чистом сервере Debian или Ubuntu направьте домен панели на IP сервера и откройте TCP 80 и 443. Выполните от root в пустом каталоге.

```bash
curl -fsSL https://raw.githubusercontent.com/shashachkaaa/Wardwave/main/install.sh -o install.sh && bash install.sh
```

[Установщик](install.sh) подготовит Docker, панель, PostgreSQL, Valkey и HTTPS. Откройте домен панели и сразу зарегистрируйте первого администратора. Пока администратора нет, зарегистрироваться может любой посетитель. Готовые образы для AMD64 и ARM64 не требуют сборки на сервере. По запросу установщик подключит страницу подписок и создаст первую ноду с хостом. На сервере ноды запустите тот же скрипт с полученным файлом подключения.

[Параметры, установка ноды и повторный запуск](docs/install/wardwave.md) · [Миграция существующей панели](docs/migrate/remnawave.md)

## Wardwave на русском

[Управление трафиком — квоты, скорость, баны и автоматизации](docs/features/traffic.md)

- [Миграция с Remnawave с сохранением данных и откатом](docs/migrate/remnawave.md)
- [Установка новой панели Wardwave](docs/install/wardwave.md)

[Backend](https://github.com/shashachkaaa/WardwaveBackend/blob/main/INSTALL.ru.md) · [Интерфейс](https://github.com/shashachkaaa/Wardwave-frontend/blob/main/INSTALL.ru.md) · [WardNode](https://github.com/shashachkaaa/WardNode/blob/main/INSTALL.ru.md) · [Страница подписок](https://github.com/shashachkaaa/Wardwave-subscription-page/blob/main/INSTALL.ru.md)

<p align="center">
  <a href="https://github.com/remnawave/panel" target="_blank" rel="noopener noreferrer" >
    <img src="https://cdn.docs.rw/logos/gh_preview.png" alt="Remnawave screenshots" width="600" height="auto">
  </a>
</p>

<p align="center">
  <a href="https://t.me/remnawave" target="_blank" rel="noopener noreferrer">
    <img src="https://img.shields.io/badge/Join%20community-Telegram-26A5E4?style=for-the-badge&logo=telegram&logoColor=white" alt="Join community on Telegram" width="220" height="auto">
  </a>
</p>


## Upstream attribution

Wardwave is based on [Remnawave](https://github.com/remnawave). The original authors, copyright notices and license remain credited.
