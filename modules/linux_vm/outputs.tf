output "admin_username" {
  description = "Admin username for the deployed Ubuntu VM"
  value       = var.admin_username
}
output "public_ip" {
  description = "The Public IP address of the created Public IP resource"
  value       = azurerm_public_ip.vm_pip.ip_address
}