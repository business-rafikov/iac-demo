output "task_definition_family" {
  description = "Family of the task definition."
  value       = aws_ecs_task_definition.this.family
}
output "task_role_arn" {
  description = "Role of the program."
  value       = aws_iam_role.task.arn
}
output "office_hours" {
  description = "Planned starts and stops. Empty where the service never stops."
  value       = keys(aws_appautoscaling_scheduled_action.office_hours)
}
