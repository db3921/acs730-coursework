terraform {
  backend "s3" {
    bucket       = "acs730-tfstate-423739922781"
    key          = "assignment2/terraform.tfstate"
    region       = "us-east-1"
    use_lockfile = true
    encrypt      = true
  }

  required_version = ">= 1.10.0"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.60"
    }
  }
}

provider "aws" {
  region = var.aws_region
}

variable "aws_region" {
  type    = string
  default = "us-east-1"
}

variable "instance_count" {
  description = "How many web servers. Two proves the inventory is dynamic; Phase 7 adds a third."
  type        = number
  default     = 2
}

variable "instance_type" {
  type    = string
  default = "t3.micro"
}

# The AL2023 AMI id changes whenever Amazon rebuilds the image.
data "aws_ssm_parameter" "al2023" {
  name = "/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64"
}

resource "aws_security_group" "web" {
  name        = "acs730-a2-web-sg"
  description = "ACS730 Assignment 2 web servers - port 80 in, nothing else"

  # Deliberately no port 22 rule. Ansible arrives over SSM, which is an
  # outbound connection from the instance on 443.
  ingress {
    description = "HTTP"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    description = "All outbound (SSM, dnf, S3)"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = { Name = "acs730-a2-web-sg", Project = "acs730", Lab = "assignment2" }
}

resource "aws_instance" "web" {
  count                  = var.instance_count
  ami                    = data.aws_ssm_parameter.al2023.value
  instance_type          = var.instance_type
  vpc_security_group_ids = [aws_security_group.web.id]

  # The Academy profile. It lets the SSM agent register, which is the whole
  # reason the instance needs no inbound port.
  iam_instance_profile = "LabInstanceProfile"

  metadata_options {
    http_tokens   = "required"
    http_endpoint = "enabled"
  }

  root_block_device {
    encrypted   = true
    volume_type = "gp3"
  }

  # These tags are the contract with Ansible: the inventory filters on Lab,
  # and keyed_groups turns Role into the group role_web. Do not change them.
  tags = {
    Name    = "acs730-a2-web-${count.index}"
    Project = "acs730"
    Lab     = "assignment2"
    Role    = "web"
  }

  lifecycle {
    ignore_changes = [ami]
  }
}

output "web_public_ips" {
  value = aws_instance.web[*].public_ip
}

output "web_instance_ids" {
  value = aws_instance.web[*].id
}

output "first_web_public_ip" {
  value = aws_instance.web[0].public_ip
}

# The highest-numbered instance: the one Phase 7 adds with instance_count=3.
output "newest_web_id" {
  value = aws_instance.web[var.instance_count - 1].id
}

output "newest_web_public_ip" {
  value = aws_instance.web[var.instance_count - 1].public_ip
}

output "security_group_id" {
  value = aws_security_group.web.id
}
