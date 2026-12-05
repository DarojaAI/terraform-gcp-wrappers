# gcp-postgres-terraform v5 needs Terraform >= 1.11 (ephemeral variables and
# write-only secret_data_wo) and hashicorp/random >= 3.7 (ephemeral random_password).
# Providers are configured by the consuming root module.
terraform {
  required_version = ">= 1.11"
}
