output "arn" {
  description = "ARN of the primary server."
  value       = aws_db_instance.this.arn
}
output "identifier" {
  description = "Identifier of the primary server."
  value       = aws_db_instance.this.identifier
}
output "replica_identifiers" {
  description = "Identifiers of the replicas."
  value       = aws_db_instance.replica[*].identifier
}
output "address" {
  description = "Address of the primary server."
  value       = aws_db_instance.this.address
}
output "master_secret_arn" {
  description = "Secret of the administrator, used only to create users."
  value       = aws_db_instance.this.master_user_secret[0].secret_arn
}
output "user_secret_arns" {
  description = "Secrets of application users."
  value       = { for name, secret in aws_secretsmanager_secret.user : name => secret.arn }
}
output "bootstrap_sql" {
  description = "Statements that create the users. Passwords are inserted from the environment as PW_<user>."
  value = join("\n", flatten([
    for name, user in var.users : concat(
      [
        "CREATE DATABASE IF NOT EXISTS `${user.schema}` CHARACTER SET utf8mb4;",
        "CREATE USER IF NOT EXISTS '${name}'@'%' IDENTIFIED BY '$${PW_${name}}' REQUIRE SSL;",
      ],
      [for grant in user.grants : "GRANT ${grant} TO '${name}'@'%';"],
    )
  ]))
}
output "user_names" {
  description = "Names of the application users."
  value       = keys(var.users)
}
output "subnet_group_name" {
  description = "Subnet group, also used for restore tests."
  value       = aws_db_subnet_group.this.name
}
