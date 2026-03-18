#!/bin/bash

# Variáveis (ajuste se tiver mudado os nomes no Terraform)
RG="eveng-lab-rg"
VM="eveng-lab-vm"

case "$1" in
  start)
    echo "⚡ Iniciando o laboratório EVE-NG..."
    az vm start --resource-group $RG --name $VM
    
    # Busca o novo IP público dinâmico (caso ele mude ao ligar)
    IP=$(az vm show -d -g $RG -n $VM --query publicIps -o tsv)
    echo "✅ Laboratório online! Acesse via HTTP ou SSH no IP: $IP"
    ;;
  
  stop)
    echo "🛑 Fazendo o deallocation do laboratório para proteger os créditos..."
    az vm deallocate --resource-group $RG --name $VM
    echo "💤 Laboratório desligado e desalocado com sucesso. Faturamento de CPU suspenso."
    ;;
  
  status)
    STATUS=$(az vm get-instance-view --name $VM --resource-group $RG --query instanceView.statuses[1].displayStatus -o tsv)
    echo "📊 Status atual da VM: $STATUS"
    ;;
  
  *)
    echo "Uso: ./lab.sh {start|stop|status}"
    exit 1
esac