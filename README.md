# Certificate expiry monitoring lab

This is a self-contained, local-only example of monitoring TLS expiry for public endpoints and certificate
files used by internal services. It does not connect to Glynac infrastructure. All `*.lab.invalid` names are
reserved placeholders; replace them only in an authorized lab and have the inventory reviewed before rollout.

## Prerequisites and one-command setup

Install Docker Engine with the Compose v2 plugin, OpenSSL, curl, and Python 3. Then run from the repository root:

```bash
make cert-monitoring-up
```

The command creates a local self-signed certificate if needed, prepares a local `.env` file, validates the
Compose configuration, and starts the stack. It does not overwrite existing certificate or webhook settings.

To deliver notifications to Mattermost on the first startup, copy `.env.example` to `.env`, replace the
placeholder `MATTERMOST_WEBHOOK_URL` with a lab channel's incoming webhook URL, and then run the setup command.
Otherwise, the setup command creates `.env` with a placeholder; replace it and run setup again. The local
`.env` is git-ignored and created with owner-only permissions; never paste a real webhook URL into tracked
configuration. The stack can run without a configured webhook, but notifications will not reach Mattermost
until the URL is set.


Open Mattermost at <http://127.0.0.1:48065> to create the lab team, account, channel, and incoming webhook. When
you copy the generated webhook into `.env`, replace its browser-facing host with `mattermost`, for example:
`http://mattermost:8065/hooks/your-generated-token`. Alertmanager uses the Compose service name to reach Mattermost.
Open Grafana at <http://127.0.0.1:43000> (first login: `admin` / `admin`, then change the password), Prometheus at
<http://127.0.0.1:49090>, and Alertmanager at <http://127.0.0.1:49093>. All published ports bind to loopback.
The demo endpoint is available only on the Compose network.

## Lab inventory

[`certificate-inventory.csv`](certificate-inventory.csv) is the certificate register template, including renewal
owners and methods. It contains examples for public domains, S3 storage, Vault, Consul, and Nomad. These entries
are examples, not evidence that the services exist or are reachable in this lab. The `demo-web` row is the
synthetic endpoint actively monitored by both exporters.

For each real lab certificate:

1. Record its owner, renewal method, and expiry source in the inventory.
2. Add its HTTPS endpoint to [`prometheus/targets.yml`](prometheus/targets.yml) for blackbox TLS probing.
3. Make the public certificate file available read-only under `certs/public/` for the file exporter, or add an
   explicit read-only volume for its authorized lab path in `compose.yml`.
4. Verify its series in Prometheus (`probe_ssl_earliest_cert_expiry` and/or `x509_cert_not_after`) and confirm
   its firing alert is delivered to the Mattermost test channel.

Do not mount private keys into the certificate exporter. The demo's private key is mounted read-only into the
synthetic HTTPS server only.

## Alerts and dashboard

Prometheus evaluates file and HTTPS-endpoint certificate expiry every 15 seconds. The 21-day alert covers
7–21 days remaining, the 7-day alert covers 1–7 days, and the 1-day alert covers the final 24 hours; expired
certificates have a separate critical alert. This avoids three duplicate alerts for a single certificate.
`EndpointProbeFailed` also reports an unreachable HTTPS target. Alertmanager groups notifications and sends
them through Mattermost's Slack-compatible incoming-webhook integration. Additional alerts report an
unavailable exporter, an unhealthy file source, and file read/parse errors so a missing or unreadable
certificate is not mistaken for a healthy inventory.
Blackbox targets use normal TLS verification by default. Only the synthetic, self-signed `demo-web` target
opts into `https_demo`; do not use that module for real services.

Grafana provisions the **Certificates by days left** panel from the dashboard JSON in
[`grafana/dashboards/certificate-expiry.json`](grafana/dashboards/certificate-expiry.json).

## Break/fix demo

Start the stack, then deliberately issue a short-lived self-signed certificate and wait for the warning:

```bash
make cert-demo-break
```

The command installs a 20-day lab certificate, restarts the demo HTTPS server and file exporter, and waits for
`CertificateExpiry21Days` to enter the firing state in Prometheus. The same expiry is visible for the HTTPS
probe. Check <http://127.0.0.1:49090/alerts> and the test Mattermost channel.

Renew it and verify that the warning resolves:

```bash
make cert-demo-fix
```

This replaces the lab certificate with a 365-day self-signed certificate, restarts the affected lab services,
and waits for the 21-day alert to clear. It does not change any external certificate.

See [`docs/runbook.md`](docs/runbook.md) for renewal runbooks and troubleshooting.

## Commands

| Command | Purpose |
|---|---|
| `make cert-monitoring-up` | Create the local demo certificate if absent and start the stack |
| `make cert-demo-break` | Issue a 20-day lab certificate and wait for the warning |
| `make cert-demo-fix` | Renew the lab certificate and wait for the warning to resolve |
| `make cert-monitoring-down` | Stop containers while preserving local data and configuration |

This is a lab starting point, not a production deployment. Before applying it elsewhere, secure Prometheus,
Alertmanager, and Grafana; use managed secrets; provision access to all certificate files; and review ownership,
retention, notification, and HA requirements with the service teams.
