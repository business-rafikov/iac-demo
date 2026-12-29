# Containers: Podman first

| Place | Tool |
|---|---|
| Computer of a developer | Rootless Podman |
| Building and testing in GitHub Actions | Rootless Podman |
| Own servers (ClickHouse) | Rootless Podman, started by systemd (Quadlet) under a user without login |
| ECS Fargate | Runtime of AWS |

Docker is not used anywhere. **Fargate is the one place without Podman:** AWS operates the runtime and offers no choice. It runs the same OCI images that Podman builds. The alternative, own servers with Podman for all services, would mean operating the distribution, scaling and replacement of containers ourselves.

## Rules for images

Every application image has to fulfil this, otherwise the service does not start:

| Rule | Reason |
|---|---|
| Built from `Containerfile` for `linux/arm64` | Cheaper processors of AWS |
| Runs as a user with a number, not root | All rights are removed |
| Writes only to `/tmp` | The file system is read-only |
| `RUN chmod 1777 /tmp` and `VOLUME ["/tmp"]` before `USER` | Fargate takes the rights of the folder from there |
| Listens on port 8080 | Set for all services |
| `GET /healthz` answers 200 without login and without asking the database | A short fault of the database must not restart all containers |
| `/app/healthcheck` ends with 0 when the service works | Check inside the container |
| `/app/start` with the argument `web`, `api`, `webhooks`, `worker --queue=…`, `scheduler` or `migrate` where needed | One image for several services |
| Ends within 60 seconds after SIGTERM | Replacement and Spot |
| Writes logs to standard output | CloudWatch |
| Contains no secrets | They arrive as variables at the start |

Values such as `DATABASE_CREDENTIALS` are JSON: `{"engine","host","port","dbname","username","password"}`. Names of all variables: `stacks/cell/services.tf`. Data stores are reached with TLS only.

## Work on a computer

```bash
podman build --platform linux/arm64 -t toolbox containers/toolbox
```

```bash
podman run --rm --read-only --cap-drop=all --tmpfs /tmp toolbox mariadb --version
```

The options of the second command are close to those in production; most problems with rights become visible there.

## Images of this repository

| Image | Contents |
|---|---|
| `toolbox` | Clients for MariaDB, Valkey, Kafka (`kafka-read <topic>`), HTTP (ClickHouse) and DNS. For creating database users and for emergencies |
| `clickhouse`, `otel-collector` | Unchanged copies; versions in `containers/copies.txt` |

Images are stored once in the account `shared`, copied to the regions of all cells and scanned for known weaknesses. A stored version cannot be overwritten.

## State of checks

Podman was not available where this configuration was written. The Containerfile and the workflows were checked by analysis only. The setup of the ClickHouse servers was checked by `bash -n` and shellcheck, not on a real server. Run the workflow **Platform images** and deploy `development` first.
