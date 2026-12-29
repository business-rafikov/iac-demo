output "vault_name" {
  description = "Vault of the cell."
  value       = aws_backup_vault.this.name
}
