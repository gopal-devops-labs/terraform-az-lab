output "ssh_command" {
  description = "Command to SSH into the deployed Ubuntu VM"
  value       = "ssh ${module.linux-vm.admin_username}@${module.linux-vm.public_ip}"
}
