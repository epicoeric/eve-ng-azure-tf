data "azurerm_public_ip" "ip_info" {
  name                = azurerm_public_ip.public_ip.name
  resource_group_name = azurerm_resource_group.rg.name
  depends_on          = [azurerm_linux_virtual_machine.vm]
}

output "eve_ng_public_ip" {
  value       = data.azurerm_public_ip.ip_info.ip_address
  description = "O IP Público para acessar o EVE-NG via SSH e Web"
}