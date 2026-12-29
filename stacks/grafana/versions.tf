terraform {
  required_version = "~> 1.17.0"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.75.0"
    }
    grafana = {
      source  = "grafana/grafana"
      version = "~> 5.3"
    }
  }
  backend "s3" {}
}

# allowed_account_ids stops a run with the login of a wrong account.
provider "aws" {
  region              = var.region
  allowed_account_ids = [var.common.account_ids[var.account]]
  default_tags {
    tags = local.default_tags
  }
}

# Address and token come from GRAFANA_URL and GRAFANA_AUTH, set by scripts/grafana.sh for
# one run. Grafana is reachable only through the VPN, so GitHub cannot apply this stack.
provider "grafana" {}
