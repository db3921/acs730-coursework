packer {
  required_plugins {
    amazon = {
      source  = "github.com/hashicorp/amazon"
      version = "~> 1.3"
    }
    ansible = {
      source  = "github.com/hashicorp/ansible"
      version = "~> 1.1"
    }
  }
}

# Every variable needs a default: validate does not read the shell environment.
variable "aws_region" {
  type    = string
  default = "us-east-1"
}

variable "instance_type" {
  type    = string
  default = "t3.micro"
}

variable "ami_name_prefix" {
  type    = string
  default = "acs730-a2-web"
}

variable "playbook_file" {
  type    = string
  default = "../ansible/site.yml"
}

locals {
  stamp = formatdate("YYYYMMDD-hhmmss", timestamp())
}

source "amazon-ebs" "web" {
  region        = var.aws_region
  instance_type = var.instance_type
  ssh_username  = "ec2-user"
  ami_name      = "${var.ami_name_prefix}-${local.stamp}"

  # Packer's temporary security group would otherwise open 22 to 0.0.0.0/0
  # for the length of the build. This limits it to this machine's public IP.
  temporary_security_group_source_public_ip = true

  # A filter, not a data source: resolves at build time, so validate stays offline.
  source_ami_filter {
    filters = {
      name                = "al2023-ami-2023.*-kernel-6.1-x86_64"
      virtualization-type = "hvm"
      root-device-type    = "ebs"
    }
    owners      = ["amazon"]
    most_recent = true
  }

  # AMI tags only. The build instance gets no Lab/Role tags, so it never
  # appears in the dynamic inventory.
  tags = {
    Name    = "${var.ami_name_prefix}-${local.stamp}"
    Project = "acs730"
    Lab     = "assignment2"
    Role    = "web"
  }

  snapshot_tags = {
    Name    = "${var.ami_name_prefix}-${local.stamp}"
    Project = "acs730"
    Lab     = "assignment2"
  }
}

build {
  name    = "golden-web"
  sources = ["source.amazon-ebs.web"]

  # The SAME role the pipeline runs - one definition, two delivery paths.
  provisioner "ansible" {
    playbook_file = "${path.root}/${var.playbook_file}"
    user          = "ec2-user"

    # Talk straight to the build instance instead of through Packer's SSH
    # adapter. This is what works with current OpenSSH.
    use_proxy = false

    ansible_env_vars = ["ANSIBLE_HOST_KEY_CHECKING=False"]

    extra_arguments = [
      "--scp-extra-args", "'-O'",
      "--extra-vars", "build_tag=golden-ami"
    ]
  }

  # Second, independent proof that an instance came from this image:
  # nothing in the role creates /baked.html.
  provisioner "file" {
    source      = "${path.root}/files/index.html"
    destination = "/tmp/baked.html"
  }

  provisioner "shell" {
    inline = [
      "sudo install -o acs730web -g acs730web -m 0644 /tmp/baked.html /opt/acs730-web/baked.html"
    ]
  }
}
