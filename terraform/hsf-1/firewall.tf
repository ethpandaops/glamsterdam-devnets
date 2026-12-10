////////////////////////////////////////////////////////////////////////////////////////
//                              DIGITALOCEAN FIREWALLS
////////////////////////////////////////////////////////////////////////////////////////
variable "el_p2p_extra_source_addresses" {
  description = "Extra CIDRs allowed to reach EL p2p 30303 (e.g. xatu-mimicry utility cluster)"
  type        = list(string)
  default = [
    # ethpandaops utility-cluster (k3s agents running xatu-mimicry-glamsterdam-hsf-1)
    "65.21.20.189/32",
    "65.21.22.164/32",
    "65.21.20.117/32",
    "95.217.150.56/32",
    "157.180.55.240/32",
    "157.180.55.239/32",
    "157.180.55.238/32",
    "157.180.55.237/32",
    "157.180.55.236/32",
    "157.180.55.235/32",
    "157.180.55.234/32",
    "157.180.55.233/32",
    "157.180.55.232/32",
    "157.180.55.231/32",
    "157.180.55.230/32",
    "157.180.53.40/32",
    "65.21.12.183/32",
    "135.181.230.225/32",
    "95.217.150.93/32",
    "135.181.231.242/32",
    "135.181.229.240/32",
    "135.181.231.172/32",
    "135.181.240.181/32",
    "65.21.22.112/32",
    "37.27.239.137/32",
    "37.27.224.183/32",
    "65.109.125.217/32",
    "157.180.9.166/32",
    "65.108.31.121/32",
    "37.27.231.201/32",
    "65.109.27.108/32",
    "135.181.57.254/32",
    "65.109.30.159/32",
    "65.109.55.93/32",
    "135.181.116.111/32",
    "65.109.121.144/32",
    "37.27.130.176/32",
    "37.27.130.157/32",
    "65.109.153.160/32",
    "37.27.130.154/32",
    "37.27.123.80/32",
  ]
}

resource "digitalocean_firewall" "main" {
  count = length(local.digitalocean_vms) > 0 ? 1 : 0
  name  = "${var.ethereum_network}-nodes"
  tags = [
    "EthNetwork:${var.ethereum_network}"
  ]

  // SSH
  inbound_rule {
    protocol         = "tcp"
    port_range       = "22"
    source_addresses = ["0.0.0.0/0", "::/0"]
  }

  // Allow all inbound ICMP
  inbound_rule {
    protocol         = "icmp"
    source_addresses = ["0.0.0.0/0", "::/0"]
  }

  // Nginx / Web
  inbound_rule {
    protocol         = "tcp"
    port_range       = "80"
    source_addresses = ["0.0.0.0/0", "::/0"]
  }

  inbound_rule {
    protocol         = "tcp"
    port_range       = "443"
    source_addresses = ["0.0.0.0/0", "::/0"]
  }

  // Consensus layer p2p port
  inbound_rule {
    protocol         = "tcp"
    port_range       = "9000-9001"
    source_addresses = ["0.0.0.0/0", "::/0"]
  }
  inbound_rule {
    protocol         = "udp"
    port_range       = "9000-9002"
    source_addresses = ["0.0.0.0/0", "::/0"]
  }
  // Prysm QUIC port (default p2p-quic-port=13000)
  inbound_rule {
    protocol         = "udp"
    port_range       = "13000"
    source_addresses = ["0.0.0.0/0", "::/0"]
  }

  // Execution layer p2p port: our droplets only. Chain id 560048 + hoodi's fork id until
  // our amsterdamTime, so real hoodi peers would otherwise connect. Open to 0.0.0.0/0
  // after the fork (fork ids differ then) so external syncers can join.
  inbound_rule {
    protocol         = "tcp"
    port_range       = "30303"
    source_tags      = ["EthNetwork:${var.ethereum_network}"]
    source_addresses = length(var.el_p2p_extra_source_addresses) > 0 ? var.el_p2p_extra_source_addresses : null
  }
  inbound_rule {
    protocol         = "udp"
    port_range       = "30303"
    source_tags      = ["EthNetwork:${var.ethereum_network}"]
    source_addresses = length(var.el_p2p_extra_source_addresses) > 0 ? var.el_p2p_extra_source_addresses : null
  }
  inbound_rule {
    protocol         = "tcp"
    port_range       = "42069"
    source_addresses = ["0.0.0.0/0", "::/0"]
  }
  inbound_rule {
    protocol         = "udp"
    port_range       = "42069"
    source_addresses = ["0.0.0.0/0", "::/0"]
  }

  // Engine rpc-snooper api
  inbound_rule {
    protocol         = "tcp"
    port_range       = "8961"
    source_addresses = ["0.0.0.0/0", "::/0"]
  }

  // TYSM control API (bad-tysm reaches back on this port)
  inbound_rule {
    protocol         = "tcp"
    port_range       = "8675"
    source_addresses = ["0.0.0.0/0", "::/0"]
  }

  // Allow all outbound traffic
  outbound_rule {
    protocol              = "tcp"
    port_range            = "1-65535"
    destination_addresses = ["0.0.0.0/0", "::/0"]
  }
  outbound_rule {
    protocol              = "udp"
    port_range            = "1-65535"
    destination_addresses = ["0.0.0.0/0", "::/0"]
  }
  outbound_rule {
    protocol              = "icmp"
    destination_addresses = ["0.0.0.0/0", "::/0"]
  }
  depends_on = [digitalocean_project_resources.droplets]
}

resource "digitalocean_firewall" "bootnode" {
  count = contains(keys(digitalocean_droplet.main), "bootnode-1") ? 1 : 0
  name  = "${var.ethereum_network}-nodes-bootnode"
  tags = [
    "bootnode:${var.ethereum_network}"
  ]

  // DNS
  inbound_rule {
    protocol         = "tcp"
    port_range       = "53"
    source_addresses = ["0.0.0.0/0", "::/0"]
  }
  inbound_rule {
    protocol         = "udp"
    port_range       = "53"
    source_addresses = ["0.0.0.0/0", "::/0"]
  }

  // Bootnodoor P2P
  inbound_rule {
    protocol         = "tcp"
    port_range       = "9010"
    source_addresses = ["0.0.0.0/0", "::/0"]
  }
  inbound_rule {
    protocol         = "udp"
    port_range       = "9010"
    source_addresses = ["0.0.0.0/0", "::/0"]
  }

  depends_on = [digitalocean_project_resources.droplets]
}

resource "digitalocean_firewall" "mev_relay" {
  count = contains(keys(digitalocean_droplet.main), "mev-relay-1") ? 1 : 0
  name  = "${var.ethereum_network}-nodes-mev-relay"
  tags  = ["mev-relay:${var.ethereum_network}"]

  // mev-relay ports
  inbound_rule {
    protocol         = "tcp"
    port_range       = "9060-9062"
    source_addresses = ["0.0.0.0/0", "::/0"]
  }
  depends_on = [digitalocean_project_resources.droplets]
}

////////////////////////////////////////////////////////////////////////////////////////
//                              HETZNER FIREWALLS
////////////////////////////////////////////////////////////////////////////////////////
resource "hcloud_firewall" "machine_firewall" {
  count = local.hetzner_has_servers ? 1 : 0
  name  = "${var.ethereum_network}-firewall"

  apply_to {
    label_selector = "EthNetwork=${var.ethereum_network}"
  }

  // SSH
  rule {
    description = "Allow SSH"
    direction   = "in"
    protocol    = "tcp"
    port        = "22"
    source_ips  = ["0.0.0.0/0", "::/0"]
  }

  // Allow all inbound ICMP
  rule {
    description = "Allow all inbound ICMP"
    direction   = "in"
    protocol    = "icmp"
    source_ips  = ["0.0.0.0/0", "::/0"]
  }

  // Nginx / Web
  rule {
    description = "Allow HTTP"
    direction   = "in"
    protocol    = "tcp"
    port        = "80"
    source_ips  = ["0.0.0.0/0", "::/0"]
  }

  rule {
    description = "Allow HTTPS"
    direction   = "in"
    protocol    = "tcp"
    port        = "443"
    source_ips  = ["0.0.0.0/0", "::/0"]
  }

  // Consensus layer p2p port
  rule {
    description = "Allow consensus p2p port TCP"
    direction   = "in"
    protocol    = "tcp"
    port        = "9000-9002"
    source_ips  = ["0.0.0.0/0", "::/0"]
  }

  rule {
    description = "Allow consensus p2p port UDP"
    direction   = "in"
    protocol    = "udp"
    port        = "9000-9002"
    source_ips  = ["0.0.0.0/0", "::/0"]
  }

  // Prysm QUIC port (default p2p-quic-port=13000)
  rule {
    description = "Allow Prysm QUIC port UDP"
    direction   = "in"
    protocol    = "udp"
    port        = "13000"
    source_ips  = ["0.0.0.0/0", "::/0"]
  }

  // Execution layer p2p Port
  rule {
    description = "Allow execution p2p port TCP"
    direction   = "in"
    protocol    = "tcp"
    port        = "30303"
    source_ips  = ["0.0.0.0/0", "::/0"]
  }

  rule {
    description = "Allow execution p2p port UDP"
    direction   = "in"
    protocol    = "udp"
    port        = "30303"
    source_ips  = ["0.0.0.0/0", "::/0"]
  }

  rule {
    description = "Allow execution torrent port TCP"
    direction   = "in"
    protocol    = "tcp"
    port        = "42069"
    source_ips  = ["0.0.0.0/0", "::/0"]
  }

  rule {
    description = "Allow execution torrent port UDP"
    direction   = "in"
    protocol    = "udp"
    port        = "42069"
    source_ips  = ["0.0.0.0/0", "::/0"]
  }

  // Engine rpc-snooper api
  rule {
    description = "Allow engine snooper api port TCP"
    direction   = "in"
    protocol    = "tcp"
    port        = "8961"
    source_ips  = ["0.0.0.0/0", "::/0"]
  }

  // TYSM control API (bad-tysm reaches back on this port)
  rule {
    description = "Allow TYSM control API port TCP"
    direction   = "in"
    protocol    = "tcp"
    port        = "8675"
    source_ips  = ["0.0.0.0/0", "::/0"]
  }

  // Allow all outbound traffic
  rule {
    description     = "Allow all outbound traffic TCP"
    direction       = "out"
    protocol        = "tcp"
    port            = "1-65535"
    destination_ips = ["0.0.0.0/0", "::/0"]
  }

  rule {
    description     = "Allow all outbound traffic UDP"
    direction       = "out"
    protocol        = "udp"
    port            = "1-65535"
    destination_ips = ["0.0.0.0/0", "::/0"]
  }

  rule {
    description     = "Allow all outbound traffic ICMP"
    direction       = "out"
    protocol        = "icmp"
    destination_ips = ["0.0.0.0/0", "::/0"]
  }
}

resource "hcloud_firewall" "bootnode_firewall" {
  count = contains(keys(hcloud_server.main), "bootnode-1") ? 1 : 0
  name  = "${var.ethereum_network}-bootnode-firewall"

  apply_to {
    label_selector = "bootnode=${var.ethereum_network}"
  }

  // DNS
  rule {
    description = "Allow DNS UDP"
    direction   = "in"
    protocol    = "udp"
    port        = "53"
    source_ips  = ["0.0.0.0/0", "::/0"]
  }
  rule {
    description = "Allow DNS TCP"
    direction   = "in"
    protocol    = "tcp"
    port        = "53"
    source_ips  = ["0.0.0.0/0", "::/0"]
  }

  // Bootnodoor P2P
  rule {
    description = "Allow Bootnodoor P2P port TCP"
    direction   = "in"
    protocol    = "tcp"
    port        = "9010"
    source_ips  = ["0.0.0.0/0", "::/0"]
  }
  rule {
    description = "Allow Bootnodoor P2P port UDP"
    direction   = "in"
    protocol    = "udp"
    port        = "9010"
    source_ips  = ["0.0.0.0/0", "::/0"]
  }
}

resource "hcloud_firewall" "mev_relay_firewall" {
  count = contains(keys(hcloud_server.main), "mev-relay-1") ? 1 : 0
  name  = "${var.ethereum_network}-mev-relay-firewall"

  apply_to {
    label_selector = "mev=${var.ethereum_network}"
  }

  // mev-relay ports
  rule {
    description = "Allow MEV Relay ports"
    direction   = "in"
    protocol    = "tcp"
    port        = "9060-9062"
    source_ips  = ["0.0.0.0/0", "::/0"]
  }
}
