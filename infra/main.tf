terraform {
  required_providers {
    aws = { source = "hashicorp/aws", version = "~> 5.0" }
    tls = { source = "hashicorp/tls", version = "~> 4.0" }
  }
}

provider "aws" {
  region = var.aws_region
}

variable "aws_region" {
  default = "ap-south-1"
}

variable "instance_type" {
  default = "t3.small"
}

# ---------- SSH key ----------
resource "tls_private_key" "deploy" {
  algorithm = "RSA"
  rsa_bits  = 4096
}

resource "aws_key_pair" "deploy" {
  key_name   = "safecircle-deploy"
  public_key = tls_private_key.deploy.public_key_openssh
}

resource "local_file" "pem" {
  content         = tls_private_key.deploy.private_key_pem
  filename        = "${path.module}/safecircle-deploy.pem"
  file_permission = "0400"
}

# ---------- Security group ----------
resource "aws_security_group" "web" {
  name        = "safecircle-web"
  description = "SSH + HTTP + HTTPS"

  ingress {
    description = "SSH"
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }
  ingress {
    description = "HTTP (Caddy ACME + redirect)"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }
  ingress {
    description = "HTTPS"
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }
  ingress {
    description = "HTTPS UDP (HTTP/3)"
    from_port   = 443
    to_port     = 443
    protocol    = "udp"
    cidr_blocks = ["0.0.0.0/0"]
  }
  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

# ---------- IAM for SES + SNS ----------
resource "aws_iam_user" "alerts" {
  name = "safecircle-alerts"
}

resource "aws_iam_user_policy" "alerts" {
  name = "safecircle-ses-sns"
  user = aws_iam_user.alerts.name

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = ["ses:SendEmail", "ses:SendRawEmail"]
        Resource = "*"
      },
      {
        Effect   = "Allow"
        Action   = ["sns:Publish"]
        Resource = "*"
      }
    ]
  })
}

resource "aws_iam_access_key" "alerts" {
  user = aws_iam_user.alerts.name
}

# ---------- EC2 ----------
data "aws_ami" "ubuntu" {
  most_recent = true
  owners      = ["099720109477"] # Canonical
  filter {
    name   = "name"
    values = ["ubuntu/images/hvm-ssd-gp3/ubuntu-noble-24.04-amd64-server-*"]
  }
}

resource "aws_instance" "app" {
  ami                    = data.aws_ami.ubuntu.id
  instance_type          = var.instance_type
  key_name               = aws_key_pair.deploy.key_name
  vpc_security_group_ids = [aws_security_group.web.id]

  root_block_device {
    volume_size = 20
  }

  user_data = <<-SETUP
    #!/bin/bash
    apt-get update -y
    apt-get install -y docker.io docker-compose-v2
    systemctl enable docker
    usermod -aG docker ubuntu
  SETUP

  tags = { Name = "safecircle" }
}

# ---------- Elastic IP ----------
resource "aws_eip" "app" {
  instance = aws_instance.app.id
  domain   = "vpc"
}

# ---------- Outputs ----------
output "elastic_ip" {
  value = aws_eip.app.public_ip
}

output "ssh_command" {
  value = "ssh -i safecircle-deploy.pem ubuntu@${aws_eip.app.public_ip}"
}

output "ses_access_key_id" {
  value = aws_iam_access_key.alerts.id
}

output "ses_secret_access_key" {
  value     = aws_iam_access_key.alerts.secret
  sensitive = true
}
