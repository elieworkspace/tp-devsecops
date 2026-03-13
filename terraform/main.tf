terraform {
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }
}

provider "aws" {
  region  = "eu-west-3"
  profile = "tp-devsecops"
}

# Bloc de données pour récupérer la dernière version d'Amazon Linux 2023
data "aws_ami" "al2023" {
  most_recent = true
  owners      = ["amazon"]

  filter {
    name   = "name"
    values = ["al2023-ami-2023.*-x86_64"]
  }
}

# 1. Clé SSH pour accéder à l'instance
# On utilise le chemin absolu Windows et votre clé existante id_ed25519.pub
resource "aws_key_pair" "deployer" {
  key_name   = "tp-devsecops-terraform"
  public_key = file("C:/Users/enkao/.ssh/id_ed25519.pub")
}

# 2. Groupe de sécurité (Pare-feu)
resource "aws_security_group" "web_and_ssh" {
  name        = "web-and-ssh-terraform"
  description = "SSH restreint + HTTP + HTTPS"

  ingress {
    description = "SSH"
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  ingress {
    description = "HTTP"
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

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

# 3. Instance EC2 (Le serveur)
resource "aws_instance" "tp_instance" {
  ami                    = data.aws_ami.al2023.id
  instance_type          = "t3.micro" # Changé de t2.micro à t3.micro pour l'éligibilité Free Tier
  key_name               = aws_key_pair.deployer.key_name
  vpc_security_group_ids = [aws_security_group.web_and_ssh.id]

  root_block_device {
    volume_size = 8
    volume_type = "gp3"
    encrypted   = true
  }

  tags = {
    Name        = "DevSecOps-TP"
    Environment = "student"
    ManagedBy   = "terraform"
  }
}

# Output pour récupérer l'IP automatiquement
output "public_ip" {
  value = aws_instance.tp_instance.public_ip
}