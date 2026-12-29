terraform {
  required_version = "~> 1.17.0"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.75.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.9.0"
    }
  }
  backend "s3" {}
}

# allowed_account_ids stops a run with the login of a wrong account.
provider "aws" {
  region              = var.region
  allowed_account_ids = [var.common.account_ids[var.account]]
  default_tags {
    tags = merge(local.default_tags, { Cell = var.cell })
  }
}

# Public DNS lives in the shared account; the roles reach only names of this cell. A plan takes
# the role that can only read.
provider "aws" {
  alias  = "dns"
  region = "us-east-1"
  assume_role {
    role_arn = "arn:aws:iam::${var.common.account_ids["shared"]}:role/${var.common.project}-dns-${var.cell}${var.dns_access == "read" ? "-read" : ""}"
  }
}
