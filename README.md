<p align="center"><img src="alzaix-logo.png" alt="ALZAIX AI Gateway" width="640"></p>

# ALZAIX AI Gateway · installer

**The AI control plane for your company.** LLMs, agents, MCP servers and APIs with policies, costs and observability in one place, running in your own environment.

This repository holds only the installer. The product runs from the public images `ghcr.io/alzaix-ai-gateway/gateway` and `ghcr.io/alzaix-ai-gateway/migrate`; the source code is not public.

## 1. Get a license

- **Free 30-day trial:** [alzaix.ai/#trial](https://alzaix.ai/#trial) (work e-mail, no credit card).
- **Paid plans:** [alzaix.ai/#pricing](https://alzaix.ai/#pricing).

The license arrives by e-mail and starts with `alzaix1.`.

## 2. Install

Requirements: Linux or macOS with Docker 24+ and Docker Compose v2, 2 vCPU, 4 GB of memory and 20 GB of disk. On Windows, see [Windows](#windows).

```bash
curl -fsSLO https://github.com/alzaix-ai-gateway/installer/releases/latest/download/install.sh
bash install.sh
```

You can run it from any folder. It asks for:

1. **Install folder** (default `~/alzaix`): where `compose.yaml` and `.env` live. It does not need to be the folder you are in.
2. **Organization name** and **license**.
3. **Local port** (default `8080`; if it is taken, the next free port is suggested).

It then generates random passwords in `.env` (mode 600, folder mode 700), starts PostgreSQL, applies the database migrations and starts the gateway. At the end it shows the console address and the `admin` password once: store it in your password vault, together with a copy of `.env`.

To check the file before running it, compare it with the `install.sh.sha256` published in the release:

```bash
curl -fsSLO https://github.com/alzaix-ai-gateway/installer/releases/latest/download/install.sh.sha256
shasum -a 256 -c install.sh.sha256
```

Unattended install (asks nothing): `ALZAIX_DIR=/opt/alzaix ALZAIX_PORT=8080 ALZAIX_ORG="My Company" ALZAIX_LICENSE="alzaix1...." bash install.sh`.

### Folder and port

| To | Do |
|---|---|
| Find the installation | the installer prints it at the end; by default `~/alzaix` |
| Change the port later | `cd <install folder> && ALZAIX_PORT=9090 bash install.sh` (keeps passwords and data) |
| Run commands | always from the install folder: `docker compose ...` reads `compose.yaml` and `.env` there |

The port is published on `127.0.0.1` only: other machines cannot reach it until you put an HTTPS proxy in front (see [Security](#security)).

### Windows

The images are Linux containers.

- **Windows 10 or 11:** install Docker Desktop with the WSL 2 backend, open an **Ubuntu (WSL)** terminal and run the same two commands above. The console opens in the Windows browser at `http://localhost:<port>/console/`.
- **Windows Server:** Docker Desktop is not supported on Windows Server. Use a Linux server or a Linux virtual machine (for example, Hyper-V with Ubuntu Server) and install there.
- Docker Desktop requires a paid Docker subscription in companies with 250 or more employees or more than US$ 10 million in annual revenue. Docker Engine on a Linux server has no such requirement.

## 3. First steps

1. Open the console address shown by the installer (`http://localhost:8080/console/` with the default port) and sign in as `admin` with the password it showed.
2. Under **Providers**, add the keys of your AI accounts (they are stored encrypted).
3. Under **Applications**, create an application and copy its ALZAIX key (it starts with `alzaix_`).
4. In your application, change only the base URL to `http://localhost:<port>/v1` and use the ALZAIX key.

## Security

What the installer already does:

- The gateway listens on `127.0.0.1` only; PostgreSQL is not published at all.
- Random passwords and encryption key in `.env` (mode 600) inside a folder with mode 700.
- The gateway container is read-only, runs as a non-root user, with no Linux capabilities and `no-new-privileges`.
- Provider keys and conversations are stored encrypted with `ALZAIX_ENCRYPTION_KEY`.

What is up to you:

1. **Access from other machines only through HTTPS.** The console password travels with every request. Example with Caddy (automatic certificate):

   ```
   ai.yourcompany.com {
     reverse_proxy 127.0.0.1:8080
   }
   ```

   Open only port 443 in the firewall. Never publish the gateway port directly.
2. **Back up `.env` and the database** (see below) and keep `.env` in a password vault.
3. **Upgrade** when a new release is published (watch this repository: *Watch → Custom → Releases*).
4. **More than one administrator, or individual audit trails:** use SSO (below). Without SSO there is a single `admin` user.

## Single sign-on (SSO)

The console can sign people in with your identity provider (Microsoft Entra ID, Okta, Google, Keycloak and others that speak OpenID Connect), with profiles such as administrator, manager, audit and analytics. Requirements: the gateway behind HTTPS (see above), a public OIDC client with PKCE whose redirect URI is `https://<your address>/console/index.html`, and access tokens carrying your audience and a `tenant_id` claim with the `ALZAIX_TENANT_ID` value from `.env`.

Turning SSO on also requires registering the first administrator's identity, so it is done with our help for now: write to [contact@alzaix.ai](mailto:contact@alzaix.ai) with your identity provider name. A guided setup in the console is on the way.

## Custom settings

Upgrades rewrite `compose.yaml`. Put your own settings in `compose.override.yaml` in the same folder; Docker Compose merges it automatically and upgrades never touch it. Example:

```yaml
services:
  gateway:
    environment:
      ALZAIX_SOME_SETTING: value
```

## Upgrade, stop and remove

| Action | Command |
|---|---|
| Upgrade to the latest version | `cd <install folder> && curl -fsSLO https://github.com/alzaix-ai-gateway/installer/releases/latest/download/install.sh && bash install.sh` (passwords and data are kept) |
| View logs | `docker compose logs -f gateway` |
| Stop | `docker compose down` |
| Back up the database | `docker compose exec -T db pg_dumpall -U postgres > backup-$(date +%F).sql` |
| Remove everything, including data | `docker compose down -v` |

Run these commands from the install folder (`~/alzaix` by default).

Keep `.env` with your backups: without `ALZAIX_ENCRYPTION_KEY`, the stored provider keys and conversations cannot be read.

## What leaves your environment

Nothing from your applications. Conversations, AI keys and data stay in your database. On paid plans, once a day the gateway sends the license portal only the month's totals (calls, applications, providers and MCP servers) and receives the renewed license. The trial makes no outbound calls.

## License and support

Use of the images is subject to the terms of use at [alzaix.ai](https://alzaix.ai). Questions and support: [contact@alzaix.ai](mailto:contact@alzaix.ai).
