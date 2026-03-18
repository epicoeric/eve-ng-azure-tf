# ☁️ EVE-NG Azure Automator: Ephemeral NetDevOps Lab

Este repositório contém uma solução completa de Infraestrutura como Código (IaC) para provisionar, gerenciar e destruir um laboratório de redes EVE-NG (Community Edition) na Microsoft Azure de forma 100% automatizada. 

Desenvolvido com foco em **FinOps** e resiliência, este projeto permite que engenheiros de rede e desenvolvedores NetDevOps subam ambientes efêmeros para validar topologias, testar automações e executar ferramentas de segurança (como scripts de detecção de Rogue DHCP, por exemplo) pagando apenas pelos minutos de computação utilizados.

## 🏗️ Decisões de Arquitetura

* **Terraform (IaC):** Responsável por provisionar toda a fundação de rede (VNet, Subnet, NSG, IP Público Standard) e a máquina virtual (Série Dsv3 com suporte a Nested Virtualization).
* **Zero-Touch Provisioning (Cloud-init):** A instalação do EVE-NG é injetada nativamente no hypervisor da Azure via `custom_data`. Isso elimina a necessidade de ferramentas de gerência de configuração externas na etapa de *bootstrap*, contornando problemas clássicos de conflito de dependência de pacotes (ex: versões do Python no Ubuntu 20.04).
* **FinOps (Deallocation Script):** Um *wrapper* em Bash (`lab.sh`) foi criado para interagir com a API da Azure, garantindo o *deallocation* correto da máquina (interrompendo a cobrança de CPU e RAM) em vez de um simples *shutdown* no sistema operacional.

---

## 🚀 Pré-requisitos

Antes de clonar e executar este projeto, certifique-se de ter as seguintes ferramentas instaladas no seu ambiente local (Windows WSL, macOS ou Linux):

1. **[Terraform](https://developer.hashicorp.com/terraform/downloads)** (v1.0+)
2. **[Azure CLI](https://learn.microsoft.com/en-us/cli/azure/install-azure-cli)**
3. **Chave SSH local:** O Terraform buscará automaticamente sua chave pública em `~/.ssh/id_rsa.pub` para injetar na VM. Se não possuir uma, gere com o comando `ssh-keygen -t rsa -b 4096`.

---

## 🛠️ Passo a Passo: Deploy da Infraestrutura

### 1. Autenticação na Azure
Faça o login na sua conta da Microsoft Azure. Uma janela do navegador será aberta para confirmar suas credenciais.
```bash
az login
```

### 2. Inicialização do Repositório
Clone este repositório, entre no diretório e inicialize os provedores do Terraform:
```bash
git clone [https://github.com/SEU_USUARIO/eve-ng-azure-tf.git](https://github.com/SEU_USUARIO/eve-ng-azure-tf.git)
cd eve-ng-azure-tf
terraform init
```

### 3. Validação e Provisionamento
Verifique o plano de execução para garantir que os recursos serão criados corretamente:
```bash
terraform plan
```
Se tudo estiver correto, inicie a construção do ambiente:
```bash
terraform apply
```
*(Digite `yes` quando solicitado. O processo na Azure leva cerca de 2 a 3 minutos).*

### 4. Acompanhando a Instalação (Cloud-init)
Após o Terraform retornar o seu IP Público (`eve_ng_public_ip`), a VM estará online, mas o EVE-NG estará sendo compilado em *background* pelo Cloud-init. 
Para acompanhar o progresso em tempo real, conecte-se via SSH e leia o log:
```bash
ssh eveadmin@<SEU_IP_PUBLICO>
tail -f /var/log/cloud-init-output.log
```
Quando o log finalizar, reinicie a máquina para carregar o novo kernel:
```bash
sudo reboot
```

### 5. Acesso ao Laboratório
Abra o seu navegador e acesse a interface web do EVE-NG via HTTP:
* **URL:** `http://<SEU_IP_PUBLICO>`
* **User:** `admin`
* **Password:** `eve`
*(Recomendação: Escolha a opção "HTML5" no console para abrir as linhas de comando dos roteadores direto no navegador).*

---

## 💰 Gerenciamento de Custos (FinOps)

Ambientes de nuvem cobram por hora. Para evitar surpresas na fatura, utilize o script `lab.sh` para gerenciar o estado da sua máquina de forma inteligente. 

Dê permissão de execução ao script (necessário apenas na primeira vez):
```bash
chmod +x lab.sh
```

**Comandos disponíveis:**

* **Desligar e parar cobrança de CPU/RAM:**
  ```bash
  ./lab.sh stop
  ```
* **Religar o laboratório para novos testes:**
  ```bash
  ./lab.sh start
  ```
* **Verificar o estado atual da VM na Azure:**
  ```bash
  ./lab.sh status
  ```

---

## 🧹 Destruição Total (Teardown)

Se você terminou todos os seus testes de desenvolvimento e não precisa mais das configurações salvas no disco rígido do laboratório, destrua toda a infraestrutura com um único comando:

```bash
terraform destroy
```
*(Esse comando apaga a VM, Rede, Firewall, IP e Resource Group, zerando completamente qualquer custo associado).*

---

# 🇺🇸 English Version

This repository contains a complete Infrastructure as Code (IaC) solution to provision, manage, and destroy an EVE-NG (Community Edition) network lab on Microsoft Azure in a fully automated way.

Built with **FinOps** and resilience in mind, this project allows network engineers and NetDevOps practitioners to spin up ephemeral environments to validate topologies, test automation, and run security tooling, paying only for the compute time actually used.

## 🏗️ Architecture Decisions

* **Terraform (IaC):** Responsible for provisioning the full network foundation (VNet, Subnet, NSG, Standard Public IP) and the virtual machine (Dsv3 series with Nested Virtualization support).
* **Zero-Touch Provisioning (Cloud-init):** The EVE-NG installation is injected directly into the Azure hypervisor through `custom_data`. This removes the need for external configuration management tools during the bootstrap phase and avoids common package dependency conflicts such as Python version issues on Ubuntu 20.04.
* **FinOps (Deallocation Script):** A Bash wrapper (`lab.sh`) was created to interact with the Azure API, ensuring the VM is properly deallocated, which stops CPU and RAM billing instead of performing only a guest OS shutdown.

---

## 🚀 Prerequisites

Before cloning and running this project, make sure the following tools are installed on your local environment (Windows WSL, macOS, or Linux):

1. **[Terraform](https://developer.hashicorp.com/terraform/downloads)** (v1.0+)
2. **[Azure CLI](https://learn.microsoft.com/en-us/cli/azure/install-azure-cli)**
3. **Local SSH key:** Terraform will automatically read your public key from `~/.ssh/id_rsa.pub` and inject it into the VM. If you do not have one, generate it with `ssh-keygen -t rsa -b 4096`.

---

## 🛠️ Step by Step: Infrastructure Deployment

### 1. Azure Authentication
Sign in to your Microsoft Azure account. A browser window will open so you can confirm your credentials.
```bash
az login
```

### 2. Repository Initialization
Clone this repository, enter the directory, and initialize the Terraform providers:
```bash
git clone https://github.com/YOUR_USERNAME/eve-ng-azure-tf.git
cd eve-ng-azure-tf
terraform init
```

### 3. Validation and Provisioning
Review the execution plan to confirm the resources will be created correctly:
```bash
terraform plan
```
If everything looks correct, start building the environment:
```bash
terraform apply
```
*(Type `yes` when prompted. Azure provisioning usually takes around 2 to 3 minutes).*

### 4. Monitoring the Installation (Cloud-init)
After Terraform returns the public IP (`eve_ng_public_ip`), the VM will be online, but EVE-NG will still be compiling in the background through Cloud-init.
To follow the progress in real time, connect over SSH and inspect the log:
```bash
ssh eveadmin@<YOUR_PUBLIC_IP>
tail -f /var/log/cloud-init-output.log
```
When the log finishes, reboot the machine so the new kernel is loaded:
```bash
sudo reboot
```

### 5. Accessing the Lab
Open your browser and access the EVE-NG web interface over HTTP:
* **URL:** `http://<YOUR_PUBLIC_IP>`
* **User:** `admin`
* **Password:** `eve`
*(Recommendation: choose the "HTML5" console option to open router command lines directly in the browser).*

---

## 💰 Cost Management (FinOps)

Cloud environments charge for runtime. To avoid unnecessary costs, use `lab.sh` to manage the VM state properly.

Make the script executable first if needed:
```bash
chmod +x lab.sh
```

**Available commands:**

* **Stop the lab and stop CPU/RAM charges:**
  ```bash
  ./lab.sh stop
  ```
* **Start the lab again for new tests:**
  ```bash
  ./lab.sh start
  ```
* **Check the current VM state in Azure:**
  ```bash
  ./lab.sh status
  ```

---

## 🧹 Full Teardown

If you have finished your development tests and no longer need the lab data stored on disk, destroy the entire infrastructure with a single command:

```bash
terraform destroy
```
*(This command removes the VM, network, firewall, public IP, and resource group, fully eliminating the associated cost).*
