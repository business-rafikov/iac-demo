# Values for all accounts. The example values are replaced during the setup (README.md);
# scripts/tf.sh refuses to deploy while they are still here.
common = {
  project = "ecom"
  domain  = "example.com"
  owner   = "platform-team"
  # The GitHub repository with this configuration. Only its workflows may log in to AWS.
  # Numbers: gh api repos/<owner>/<repository> --jq '.owner.id, .id'
  github = {
    owner         = "example-org"
    owner_id      = "0"
    repository    = "example-infrastructure"
    repository_id = "0"
  }
  # Output organization_id of the stack organization. Images and records are open only to it.
  organization_id = "o-exampleorgid"
  account_ids = {
    management    = "111111111111"
    security      = "111111111112"
    log-archive   = "111111111113"
    backup        = "111111111114"
    shared        = "111111111115"
    development   = "111111111116"
    testing       = "111111111117"
    production-eu = "111111111118"
    production-us = "111111111119"
    production-au = "111111111120"
  }
  # Regions that each account uses. The first is its main region, the same as in
  # environments/<account>/account.tfvars. Others: copies, and us-east-1 for CloudFront.
  # The organization forbids all other regions in accounts with an environment.
  regions = {
    management    = ["eu-west-1", "us-east-1"]
    security      = ["eu-west-1", "us-east-1"]
    log-archive   = ["eu-west-1", "us-east-1"]
    backup        = ["eu-west-1", "us-east-1", "ap-southeast-2"]
    shared        = ["eu-west-1", "us-east-1", "ap-southeast-2"]
    development   = ["ap-south-1", "us-east-1"]
    testing       = ["eu-west-1", "us-east-1"]
    production-eu = ["eu-west-1", "eu-central-1", "us-east-1"]
    production-us = ["us-east-1", "us-west-2"]
    production-au = ["ap-southeast-2", "ap-southeast-4", "us-east-1"]
  }
  # Output identity_groups of the stack organization.
  identity_groups = {
    operations   = "00000000-0000-0000-0000-000000000001"
    developers   = "00000000-0000-0000-0000-000000000002"
    data-science = "00000000-0000-0000-0000-000000000003"
    support-l2   = "00000000-0000-0000-0000-000000000004"
    emergency    = "00000000-0000-0000-0000-000000000005"
    break-glass  = "00000000-0000-0000-0000-000000000006"
    billing      = "00000000-0000-0000-0000-000000000007"
  }
}
