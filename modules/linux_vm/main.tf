resource "azurerm_network_interface" "vm_nic" {
  name                = var.nic_name
  location            = var.resource_group_location
  resource_group_name = var.resource_group_name
  tags                = var.tags

  ip_configuration {
    name                          = "internal"
    subnet_id                     = var.subnet_id
    private_ip_address_allocation = "Dynamic"
    #checkov:skip=CKV_AZURE_119: This is lab environment, intentional to allow public IP assignment to the NIC
    public_ip_address_id = azurerm_public_ip.vm_pip.id
  }
}
resource "azurerm_linux_virtual_machine" "linux_vm" {
  name                       = var.vm_name
  resource_group_name        = var.resource_group_name
  location                   = var.resource_group_location
  size                       = var.vm_size
  admin_username             = var.admin_username
  tags                       = var.tags
  allow_extension_operations = false # Block all VM extensions from being installed on this VM

  network_interface_ids = [
    azurerm_network_interface.vm_nic.id
  ]

  admin_ssh_key {
    username   = var.admin_username
    public_key = var.admin_ssh_public_key
  }

  os_disk {
    caching              = "ReadWrite"
    storage_account_type = "Standard_LRS"
  }

  source_image_reference {
    publisher = var.vm_image.publisher
    offer     = var.vm_image.offer
    sku       = var.vm_image.sku
    version   = var.vm_image.version
  }
}
resource "azurerm_public_ip" "vm_pip" {
  name                = var.pip_name
  location            = var.resource_group_location
  resource_group_name = var.resource_group_name
  allocation_method   = "Static"
  sku                 = "Standard"
  tags                = var.tags
}

