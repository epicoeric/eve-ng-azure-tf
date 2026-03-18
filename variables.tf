variable "prefix" {
  description = "Prefixo para os recursos do laboratório"
  default     = "eveng-lab"
}

variable "location" {
  description = "Região da Azure"
  default     = "eastus2"
}

variable "vm_size" {
  description = "Tamanho da VM (Deve suportar Nested Virtualization - série v3 ou v4)"
  default     = "Standard_D4s_v3"
}

variable "admin_username" {
  description = "Usuário administrador da VM"
  default     = "eveadmin"
}