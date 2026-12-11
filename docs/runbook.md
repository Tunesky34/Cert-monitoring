# Certificate expiry monitoring runbook

This runbook covers the lab configuration and the three renewal methods in
[`certificate-inventory.csv`](../certificate-inventory.csv). Run commands only against authorized lab
services while testing. Before production use, the service owner must approve the hostname, renewal role,
certificate path, change window, and reload/restart command. Never copy real private keys or webhook URLs into
the repository.

## Alert response (all methods)

1. Open the alert in Mattermost and identify the certificate from `filepath`, `subject_CN`, or `instance`.
2. Find its owner and `renewal_method` in the inventory. Verify the certificate path and target are correct;
   investigate missing or duplicate series before changing a certificate.
3. Notify the listed owner and renew using the corresponding section below. Do not copy the demo certificate,
   private key, or `.lab.invalid` names to a real system.
4. Install/reload the new certificate using that service's approved procedure. Keep the prior certificate
   available for rollback until the service is verified.
5. Confirm the new expiry in Prometheus (`x509_cert_not_after` or `probe_ssl_earliest_cert_expiry`), confirm
   the probe succeeds, and wait for the alert to resolve in Prometheus, Alertmanager, and Mattermost.
6. Record the renewal date and any inventory owner/method changes. Escalate an unowned certificate to the
   platform lead; do not silence expiry alerts as a substitute for assigning an owner.

## Certbot / ACME (public domain)

**Owner:** public hostname's web/platform owner. **Example:** `www.example.com`.

1. Confirm the host, ACME account, DNS/HTTP challenge, and certificate lineage with the owner.
2. Inspect the current certificate and Certbot's renewal configuration:

   ```bash
   sudo certbot certificates
   sudo certbot renew --dry-run
   ```

3. Renew with the existing Certbot timer/hook:

   ```bash
   sudo certbot renew
   ```

4. Verify the new certificate at the configured `fullchain.pem` path and verify the service's deploy hook
   reloaded the correct listener. If no deploy hook exists, obtain owner approval before adding one; use the
   service-specific documented reload command rather than restarting unrelated services.
5. Check the endpoint with `openssl s_client -connect HOST:443 -servername HOST` and confirm the new expiry
   in Prometheus and the alert-resolution notification.

If renewal fails, preserve the current certificate, inspect `journalctl -u certbot.timer` and the Certbot log,
then correct the challenge/DNS issue with the owner. Do not delete the live lineage or force a replacement
without an approved rollback.

## Vault PKI (S3, Vault, Consul, and Nomad internal services)

**Owner:** the service owner listed in the inventory. **Issuer:** the approved Vault PKI role. Commands below
are a procedure outline: use the organization's approved Vault address, authentication method, namespace,
role, and service-specific agent/template workflow. No production Vault address, token, or secret is provided
here.

1. Check that the alert's certificate is issued by the expected Vault CA and identify its role, policy,
   CSR/key workflow, and consuming service. Confirm the Vault PKI role's TTL and renewal permissions with the
   Vault owner.
2. Use the approved Vault Agent/template or service integration to request a replacement certificate from the
   authorized role. Keep the private key local to the service; do not send it to the monitoring stack.
3. Validate issuer, SANs, chain, and validity before deployment:

   ```bash
   openssl x509 -in NEW_CERT.pem -noout -subject -issuer -dates -ext subjectAltName
   openssl verify -CAfile APPROVED_CA.pem NEW_CERT.pem
   ```

4. Install the certificate and chain atomically using the service's approved deployment path, preserve file
   ownership/modes, and trigger the documented reload/agent renewal workflow:
   - S3-compatible storage: use its TLS certificate reload procedure.
   - Vault: use the approved listener certificate/agent template workflow; ensure the replacement is not
     issued by an unintended role or CA.
   - Consul: let the configured agent/auto-encrypt workflow distribute the replacement and verify the
     affected agents/servers reload it.
   - Nomad: renew the agent/server TLS material through its configured Vault integration, then perform the
     documented rolling reload/restart to retain cluster availability.
5. Probe the actual endpoint and verify the certificate's new expiry and alert resolution.

If a Vault request is denied or returns unexpected SANs/issuer, stop and involve the Vault owner. Do not
work around Vault policy or copy another service's private key.

## Manual certificate renewal

**Owner:** service owner responsible for the certificate in the inventory. This method is for explicitly
approved certificates without automated Certbot or Vault PKI renewal.

1. Confirm the issuing CA, CSR process, SANs, key algorithm, destination, owner, and rollback procedure.
   Generate the private key and CSR on the authorized host or approved key-management system. Do not place
   private keys in the repository or exporter volume.
2. Submit the CSR through the approved CA. Validate the returned certificate and full chain:

   ```bash
   openssl req -in REQUEST.csr -noout -subject -text
   openssl x509 -in NEW_CERT.pem -noout -subject -issuer -dates -ext subjectAltName
   openssl verify -CAfile APPROVED_CA.pem NEW_CERT.pem
   ```

3. Back up the current certificate and chain to the approved secure rollback location, install the replacement
   atomically with correct ownership/mode, then use the service's approved reload/restart procedure.
4. Confirm service health and the presented certificate using the endpoint's SNI hostname. Confirm the
   exporter sees the replacement, the Prometheus series has the expected expiry, and the alert resolves.
5. Retain or retire the old certificate and key according to the service's key-retention policy.

If the new certificate fails validation or the service does not recover, roll back using the approved secure
copy and contact the owner. Never disable TLS verification as a fix.

## Lab break/fix and troubleshooting

Run from the repository root:

```bash
make cert-monitoring-up
make cert-demo-break
make cert-demo-fix
```

The break command issues a 20-day self-signed lab certificate and verifies the 21-day Prometheus alert fires.
The fix command issues a 365-day replacement and verifies the alert resolves. Both replace only
`cert-monitoring/certs/` demo material and restart only the lab `demo-web` and `cert-exporter` containers.

| Symptom | Check |
|---|---|
| No `x509_cert_not_after` series | Check `cert-exporter` logs, that the certificate is PEM encoded, and that it is under `certs/public/`. |
| No `probe_ssl_earliest_cert_expiry` series | Check `blackbox-https` target health and blackbox logs. Only the synthetic demo target uses `https_demo`, which accepts its lab self-signed certificate intentionally. |
| Certificate exporter/source alert | Check the exporter container and file-source health, then verify the watched directory, file permissions, PEM contents, and inventory mapping. |
| Alert fires but no Mattermost message | Set `MATTERMOST_WEBHOOK_URL` in the local `cert-monitoring/.env`, check Alertmanager's status/logs, and verify its receiver can reach Mattermost. |
| Alert did not resolve after fix | Check `make cert-demo-fix` output and the exporter/endpoint series; allow the next scrape and rule evaluation. |
| Real service certificate is not visible | Confirm an authorized read-only certificate mount, file permissions, target labels, and inventory path; do not mount private key directories into the exporter. |

The Mattermost URL is a secret. The Grafana demo credentials and all published ports are for a loopback-only
lab; neither is suitable for production.
