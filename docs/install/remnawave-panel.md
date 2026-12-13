---
sidebar_position: 2
title: Wardwave Panel
---

import InstallDocker from '/docs/partials/\_install_docker.md';

# Wardwave Panel

[Новая установка Wardwave](./wardwave.md) · [Миграция с Remnawave](../migrate/remnawave.md)

Wardwave Panel is the main component of Wardwave. It is used to manage users, nodes, subscriptions, and more.

<InstallDocker />

## Wardwave installer

Run the [installer](https://github.com/shashachkaaa/Wardwave/blob/main/install.sh) as root on a fresh Debian or Ubuntu host. Point the domain to your server and allow TCP ports 80 and 443.

```bash
curl -fsSL https://raw.githubusercontent.com/shashachkaaa/Wardwave/main/install.sh -o install.sh
bash install.sh panel --domain panel.example.com
```

Open the private HTTPS link printed by the installer and register the first administrator in your browser. Keep the terminal open. Optional provisioning asks you to sign in again without storing your password. Use `--sub sub.example.com` for a subscription page. See the [Russian installation guide](./wardwave.md) for node setup and external proxies. For existing data, follow the [migration guide](../migrate/remnawave.md).

The manual steps below retain the original internal service and volume names for compatibility.

## Step 1 – Download required files

```bash title="Create project directory"
mkdir /opt/remnawave && cd /opt/remnawave
```

Download [`docker-compose.yml`][compose-file] and [`.env.sample`][env-file] by running these commands:

```bash title="Get docker-compose.yml and .env.sample files"
curl -o docker-compose.yml https://raw.githubusercontent.com/shashachkaaa/WardwaveBackend/refs/heads/main/docker-compose-prod.yml && curl -o .env https://raw.githubusercontent.com/shashachkaaa/WardwaveBackend/refs/heads/main/.env.sample
```

## Step 2 – Configure the .env file

`APP_SECRET`, `METRICS_PASS`, and `WEBHOOK_SECRET_HEADER` are used for authentication and related security functions.

Generate secure keys by running the following commands:

```bash title="Generate secure keys"
sed -i "s/^APP_SECRET=.*/APP_SECRET=$(openssl rand -hex 64)/" .env && sed -i "s/^METRICS_PASS=.*/METRICS_PASS=$(openssl rand -hex 64)/" .env && sed -i "s/^WEBHOOK_SECRET_HEADER=.*/WEBHOOK_SECRET_HEADER=$(openssl rand -hex 64)/" .env
```

It is strongly recommended to change the default Postgres password.

```bash title="Change Postgres password"
pw=$(openssl rand -hex 24) && sed -i "s/^POSTGRES_PASSWORD=.*/POSTGRES_PASSWORD=$pw/" .env && sed -i "s|^\(DATABASE_URL=\"postgresql://postgres:\)[^\@]*\(@.*\)|\1$pw\2|" .env
```

Now, open the `.env` file and update the following variables:

- `FRONT_END_DOMAIN`
- `SUB_PUBLIC_DOMAIN`

`FRONT_END_DOMAIN` is the domain name where the panel will be accessible. Enter your domain name here.
Example: `panel.yourdomain.com`.

`SUB_PUBLIC_DOMAIN` – for now, just enter your panel domain and add `/api/sub` to the end.  
Example: `panel.yourdomain.com/api/sub`.

:::tip More about environment variables
You can find more information about the environment variables in the [Environment Variables](/install/environment-variables.md) page.
:::

## Step 3 – Start the containers

Start the containers by running the following command:

```bash title="Start the containers"
docker compose up -d && docker compose logs -f -t
```

After a few seconds, you should see output similar to this:

![Wardwave Panel](/install/panel_up.webp)

## Next Steps

:::danger
A reverse proxy is required to run Wardwave Panel properly.

Do not expose the services to the public internet. Use only `127.0.0.1` for Wardwave services.
:::

You can now proceed to reverse proxy installation.

<Button label="Reverse Proxy Installation" link="/install/reverse-proxies/" variant="secondary" size="md" outline style={{ marginBottom: '1rem' }} />

[compose-file]: https://raw.githubusercontent.com/shashachkaaa/WardwaveBackend/refs/heads/main/docker-compose-prod.yml
[env-file]: https://raw.githubusercontent.com/shashachkaaa/WardwaveBackend/refs/heads/main/.env.sample
