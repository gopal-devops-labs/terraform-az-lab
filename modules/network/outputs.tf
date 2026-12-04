output "subnet_id" {
  description = "The ID of the created Subnet"
  value       = azurerm_subnet.vm_subnet.id
}
