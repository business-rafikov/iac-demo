output "application_id" {
  description = "AppConfig application."
  value       = aws_appconfig_application.this.id
}
output "environment_id" {
  description = "AppConfig environment."
  value       = aws_appconfig_environment.this.environment_id
}
output "profile_id" {
  description = "AppConfig profile."
  value       = aws_appconfig_configuration_profile.this.configuration_profile_id
}
output "arn" {
  description = "ARN pattern for reading the flags."
  value       = "${aws_appconfig_application.this.arn}/environment/${aws_appconfig_environment.this.environment_id}/configuration/${aws_appconfig_configuration_profile.this.configuration_profile_id}"
}
