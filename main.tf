  # -------------------------
  # Get Ubuntu 22.04 image data
  # -------------------------
    # (required_providers are defined in provider.tf)

  # Get Ubuntu 22.04 image
  data "hcloud_image" "ubuntu" {
    name        = "ubuntu-22.04"
    most_recent = true
  }

  # SSH key handling
  resource "tls_private_key" "generated" {
    algorithm = "RSA"
    rsa_bits  = 4096
  }

  resource "hcloud_ssh_key" "default" {
    name       = "${var.cluster_name}-key"
    public_key = coalesce(
      (var.public_key_path != "" ? file(var.public_key_path) : null),
      tls_private_key.generated.public_key_openssh
    )
  }

  # We now use Ansible to provision servers instead of cloud-init

  # Create a small HA group of servers
  resource "hcloud_server" "node" {
    count       = 3
    name        = "${var.cluster_name}-node-${count.index + 1}"
    image       = data.hcloud_image.ubuntu.id
    server_type = "cpx11"
    location    = "fsn1"
    ssh_keys    = [hcloud_ssh_key.default.id]
  }

  # Create a Hetzner Load Balancer
  resource "hcloud_load_balancer" "lb" {
    name               = "${var.cluster_name}-lb"
    load_balancer_type = "lb11"
    location           = "fsn1"
  }

  # Create explicit targets for each server using the dedicated resource
  resource "hcloud_load_balancer_target" "node_targets" {
    for_each = { for s in hcloud_server.node : s.name => s }

    load_balancer_id = hcloud_load_balancer.lb.id
    type             = "server"
    server_id        = each.value.id
  }

  # Create a load balancer service (separate resource)
  resource "hcloud_load_balancer_service" "http" {
    load_balancer_id = hcloud_load_balancer.lb.id
    protocol         = "http"
    listen_port      = 80
    destination_port = 80
    proxyprotocol    = false

    health_check {
      protocol = "http"
      port     = 80
      interval = 10
      timeout  = 5
      retries  = 3
      http {
        path = "/"
      }
    }
  }

  # Generate inventory for Ansible or ad-hoc use
  resource "local_file" "ansible_inventory" {
    filename        = "${path.module}/ansible/inventories/inventory.ini"
    file_permission = "0640"

    content = <<-EOF
  [nodes]
  %{ for i, node in hcloud_server.node }
  node${i + 1} ansible_host=${node.ipv4_address} ansible_user=root ansible_ssh_private_key_file=./inventories/private_key.pem
  %{ endfor }

  [lb]
  lb-host ansible_host=${hcloud_load_balancer.lb.ipv4}

  [all:vars]
  ansible_python_interpreter=/usr/bin/python3
  ansible_ssh_common_args='-o StrictHostKeyChecking=no'
  EOF
  }

  # Write the generated private key to the ansible inventory directory so Ansible can use it
  resource "local_file" "ansible_private_key" {
    content  = tls_private_key.generated.private_key_pem
    filename = "${path.module}/ansible/inventories/private_key.pem"
    file_permission = "0600"
  }

# Run Ansible playbook locally to provision the servers after inventory is generated
resource "null_resource" "ansible_provision" {
  count = var.run_ansible ? 1 : 0

  provisioner "local-exec" {
    command = "sh -lc \"if ! command -v ansible-playbook >/dev/null 2>&1; then sudo apt-get update && sudo apt-get install -y ansible; fi; mkdir -p ${path.module}/ansible/logs; ansible-playbook --syntax-check -i ${path.module}/ansible/inventories/inventory.ini ${path.module}/playbooks/site.yml 2>&1 | tee ${path.module}/ansible/logs/syntax-$(date +%Y%m%d-%H%M%S).log\""
    environment = {
      ANSIBLE_HOST_KEY_CHECKING = "False"
      LANG = "C.UTF-8"
      LC_ALL = "C.UTF-8"
    }
  }

  # Wait for SSH on all hosts in the inventory (timeout 300s)
  provisioner "local-exec" {
    command = <<EOT
sh -lc '
for host in $(awk "/ansible_host/ {print $1":"$2}" ${path.module}/ansible/inventories/inventory.ini | awk -F"=" '{print $2}'); do
  echo "waiting for ssh on $host"
  n=0
  until nc -z -w3 $host 22 || [ $n -ge 60 ]; do
    sleep 5
    n=$((n+1))
    echo waiting...
  done
  if ! nc -z -w3 $host 22; then
    echo "timeout waiting for ssh on $host"
    exit 1
  fi
done
echo "all hosts are reachable on ssh"
'
EOT
    environment = {
      LANG = "C.UTF-8"
      LC_ALL = "C.UTF-8"
    }
  }

  provisioner "local-exec" {
    when    = destroy
    command = "echo 'Skipping full ansible run on destroy'"
  }

  # Second provisioner runs the actual playbook (only if syntax-check passes)
  provisioner "local-exec" {
  command = "sh -lc \"if ! command -v ansible-playbook >/dev/null 2>&1; then sudo apt-get update && sudo apt-get install -y ansible; fi; mkdir -p ${path.module}/ansible/logs; ansible-playbook -i ${path.module}/ansible/inventories/inventory.ini ${path.module}/playbooks/site.yml --private-key ${path.module}/ansible/inventories/private_key.pem -u root 2>&1 | tee ${path.module}/ansible/logs/run-$(date +%Y%m%d-%H%M%S).log\""
    environment = {
      ANSIBLE_HOST_KEY_CHECKING = "False"
      LANG = "C.UTF-8"
      LC_ALL = "C.UTF-8"
    }
  }

  # Ensure the provisioner runs after inventory and key are written
  depends_on = [local_file.ansible_inventory, local_file.ansible_private_key, hcloud_server.node]
}

  # Outputs
  output "load_balancer_ip" {
    value = hcloud_load_balancer.lb.ipv4
  }

  output "node_ips" {
    value = [for s in hcloud_server.node : s.ipv4_address]
  }
