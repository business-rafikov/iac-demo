mock_provider "aws" {
  source = "./tests/mocks"
  override_data {
    target = data.aws_prometheus_workspaces.this
    values = { workspace_ids = ["ws-00000000"] }
  }
}
mock_provider "grafana" {}
run "grafana" {
  command = plan
}
