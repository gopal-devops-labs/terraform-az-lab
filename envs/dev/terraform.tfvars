environment             = "dev"
appname                 = "tflab"
project                 = "terraform-az-lab"
repo                    = "github.com/gopal-devops-labs/terraform-az-lab"
address_space           = ["10.10.0.0/16"]
vm_size                 = "Standard_B2ats_v2"
vm_image                = { publisher = "Canonical", offer = "ubuntu-24_04-lts", sku = "server", version = "latest" }
admin_username          = "tflabuser"
resource_group_location = "Central US"
