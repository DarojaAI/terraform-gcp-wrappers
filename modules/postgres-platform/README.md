# postgres-platform

Organizational Terraform wrapper module for deploying PostgreSQL on GCP Compute Engine with **VPC-only defaults** and full passthrough of all underlying `gcp-postgres-terraform` variables.

## What it wraps

- [`gcp-postgres-terraform`](https://github.com/DarojaAI/gcp-postgres-terraform) pinned to `v5.2.0`. Needs Terraform >= 1.11.

## Upgrading from v2.x (module v4.x)

v3.0.0 is a breaking release. Moving a consumer to it replaces the Postgres VM once (planned; the data disk is kept and re-attached) and moves the password out of state. Follow the planned-replacement runbook in [gcp-postgres-terraform `docs/SECRETS-OUT-OF-STATE.md`](https://github.com/DarojaAI/gcp-postgres-terraform/blob/main/docs/SECRETS-OUT-OF-STATE.md) and the rollout plan in [gcp-postgres-terraform#105](https://github.com/DarojaAI/gcp-postgres-terraform/issues/105): snapshot, backup and restore drill first, a plan that replaces only the instance, then apply.

- `postgres_db_password` is now optional and ephemeral. On the upgrade, keep passing the current password (if you pass one) and keep `postgres_db_password_version = 1`, so nothing rotates on the first apply. Rotate later by bumping the version.
- `vm_changed` no longer uses a `data "google_compute_instance"` lookup (which read the old VM during a replacement and copied VM metadata into state); it compares the VM's creation time with `plantimestamp()`.
- Terraform >= 1.11 is required.
- After an apply that replaced the VM, state holds `vm_changed = true`; the next plan recomputes it as `false`, which shows up as an output-only change (`terraform plan -detailed-exitcode` returns 2). Expect one extra no-op apply in pipelines that apply whenever the plan reports changes.

### v3.1.0 (module v5.2.0), from v3.0.0

No VM replacement and no change for existing callers:

- **`aggregate_ssh_cidrs`** defaults to `true`, the module's long-standing widening of each `allow_ssh_from_cidrs` entry to its /16. Set `false` to open exactly the CIDRs you list, for example only Google's IAP range `35.235.240.0/20`. Changing it updates the SSH firewall rule in place.
- **`instance_creation_timestamp`** output: the VM's creation time. It is unknown during a plan that replaces the VM and stable otherwise. Feed it to a `terraform_data` input and point `replace_triggered_by` at that resource, and instance-scoped resources such as `google_compute_instance_iam_member` are re-created in the same apply as the VM, instead of needing a second apply.

## Differences from `postgres-stack`

| Feature | `postgres-stack` | `postgres-platform` |
|---------|-----------------|---------------------|
| `assign_external_ip` | Hardcoded `true` | Configurable, default `false` |
| `init_sql` | **Not passed through** | **Fully exposed** |
| `enable_cloud_nat` | Hardcoded `false` | Configurable, default `true` |
| `enable_monitoring` | Hardcoded `false` | Configurable, default `true` |
| Inner module name | `postgres` | `postgres` (state addresses unchanged) |

## Migration from `postgres-stack`

State addresses remain identical (`module.postgres.module.postgres.*`) because the inner module name is still `postgres`. No `terraform state mv` required.

```hcl
# Before (postgres-stack)
module "postgres" {
  source = "git::https://github.com/DarojaAI/terraform-gcp-wrappers.git//modules/postgres-stack?ref=v1.0.0"
  # init_sql not available
}

# After (postgres-platform)
module "postgres" {
  source = "git::https://github.com/DarojaAI/terraform-gcp-wrappers.git//modules/postgres-platform?ref=v3.0.0"

  init_sql = templatefile("${path.module}/init.sql.tpl", {
    schema_name = "myapp_public"
    db_name     = "myapp_database"
    db_user     = "myapp_user"
  })
}
```

## Usage

```hcl
module "postgres" {
  source = "git::https://github.com/DarojaAI/terraform-gcp-wrappers.git//modules/postgres-platform?ref=v3.0.0"

  # postgres_db_password: omit to let the module generate it (never in state)
  project_id    = var.project_id
  instance_name = "myproject-prod-pg"
  repo_prefix   = "myproject"
  environment   = "prod"

  vpc_name    = module.vpc_egress.vpc_name
  subnet_name = module.vpc_egress.subnet_name
  network_id  = module.vpc_egress.vpc_id
  subnet_id   = module.vpc_egress.subnet_id
  subnet_cidr = module.vpc_egress.subnet_cidr

  postgres_version = "16"
  postgres_db_name = "app_database"
  postgres_db_user = "app_user"
  machine_type     = "e2-micro"
  region           = "us-central1"

  # VPC-only defaults (override if needed)
  assign_external_ip = false
  enable_cloud_nat   = true

  # Schema initialization at VM boot time
  init_sql = templatefile("${path.module}/init.sql.tpl", {
    schema_name = "myapp_public"
    db_name     = "app_database"
    db_user     = "app_user"
  })

  allowed_source_cidrs = [module.vpc_egress.subnet_cidr]
  vpc_connector_cidr   = ""   # direct VPC egress; no connector
}
```

## Inputs

### Required

| Name | Type | Description |
|------|------|-------------|
| `project_id` | `string` | GCP project ID |
| `instance_name` | `string` | VM instance name |
| `repo_prefix` | `string` | Resource naming prefix |
| `environment` | `string` | Deployment environment |
| `vpc_name` | `string` | VPC network name |
| `subnet_name` | `string` | Subnet name |
| `network_id` | `string` | VPC network id/self_link |
| `subnet_id` | `string` | Subnet id/self_link |
| `subnet_cidr` | `string` | Subnet CIDR range |

### Optional

| Name | Type | Default | Description |
|------|------|---------|-------------|
| `postgres_db_password` | `string` (ephemeral) | `null` | Leave null: the module generates the password and writes it write-only to Secret Manager |
| `postgres_db_password_version` | `number` | `1` | Rotation counter: bump to rotate, never decrease |
| `postgres_version` | `string` | `"15"` | PostgreSQL major version |
| `postgres_db_name` | `string` | `"app_database"` | Application DB name |
| `postgres_db_user` | `string` | `"app_user"` | Application DB user |
| `machine_type` | `string` | `"e2-micro"` | Compute Engine machine type |
| `region` | `string` | `"us-central1"` | GCP region |
| `zone` | `string` | `"us-central1-b"` | GCP zone |
| `disk_size_gb` | `number` | `30` | Persistent disk size in GB |
| `disk_type` | `string` | `"pd-balanced"` | Disk type |
| `data_disk_snapshot` | `string` | `""` | Rollback only: create the data disk from a snapshot |
| `data_disk_name_suffix` | `string` | `""` | Rollback only: suffix for a restored data disk, e.g. `-r1` |
| `assign_external_ip` | `bool` | `false` | Assign public IP (default false for VPC-only) |
| `allow_ssh_from_cidrs` | `list(string)` | `[]` | CIDRs allowed to SSH |
| `aggregate_ssh_cidrs` | `bool` | `true` | Widen each SSH CIDR to its /16; `false` opens exactly the given CIDRs |
| `allowed_source_cidrs` | `list(string)` | `[]` | CIDRs allowed to reach PostgreSQL |
| `vpc_connector_cidr` | `string` | `""` | /28 for connector; empty = direct egress |
| `enable_backups` | `bool` | `true` | Enable daily backups to GCS |
| `backup_retention_days` | `number` | `30` | Days to retain backups |
| `backup_schedule` | `string` | `"0 2 * * *"` | Cron schedule for backups |
| `snapshot_retention_days` | `number` | `30` | Days to retain disk snapshots |
| `enable_monitoring` | `bool` | `true` | Enable Cloud Monitoring |
| `disk_usage_alert_threshold` | `number` | `80` | Disk usage alert threshold % |
| `alert_notification_channels` | `list(string)` | `[]` | Alert notification channel IDs |
| `max_connections` | `number` | `100` | Max concurrent connections |
| `shared_buffers` | `string` | `"256MB"` | PostgreSQL shared_buffers |
| `work_mem` | `string` | `"4MB"` | PostgreSQL work_mem |
| `maintenance_work_mem` | `string` | `"64MB"` | PostgreSQL maintenance_work_mem |
| `init_sql` | `string` | `""` | SQL to run after PostgreSQL install |
| `pgvector_enabled` | `bool` | `true` | Enable pgvector extension |
| `enable_cloud_nat` | `bool` | `true` | Enable Cloud NAT (required for no-external-IP) |
| `preemptible` | `bool` | `false` | Use preemptible VM |
| `github_actions_backup_reader_sa` | `string` | `""` | SA with backup bucket read access |
| `nat_project_id` | `string` | `""` | Project containing Cloud NAT router |
| `allow_github_actions_ingress` | `bool` | `false` | Allow GitHub Actions runners to connect |
| `enable_oslogin` | `bool` | `true` | Enable OS Login |
| `labels` | `map(string)` | `{}` | Labels for all resources |

## Outputs

| Name | Description |
|------|-------------|
| `internal_ip` | Internal IP of the PostgreSQL VM |
| `connection_string_internal` | Internal connection string (sensitive) |
| `instance_name` | Compute Engine instance name |
| `backup_bucket_name` | GCS backup bucket name |
| `secret_names` | Secret Manager secret names |
| `external_ip` | External IP (if assign_external_ip = true) |
| `connection_string_external` | External connection string (sensitive) |
| `vm_changed` | True when this apply created or replaced the VM (wait for boot), false when unchanged |
| `instance_creation_timestamp` | The VM's creation time; changes only when the VM is created or replaced (e.g. to re-create instance-scoped IAM via `replace_triggered_by`) |

## Examples

- [`examples/dev-nexus/`](../examples/dev-nexus/)
- [`examples/rag-research-tool/`](../examples/rag-research-tool/)
