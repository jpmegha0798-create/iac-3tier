terraform {
  required_version = ">= 1.10"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }
  backend "s3" {
    encrypt      = true
    use_lockfile = true
  }
}

provider "aws" {
  region = var.region
  default_tags {
    tags = { Environment = var.env, ManagedBy = "terraform" }
  }
}

variable "env" {
  type = string
  validation {
    condition     = contains(["dev", "qa", "prod"], var.env)
    error_message = "env must be dev, qa or prod."
  }
}
variable "region" { type = string }
variable "state_bucket" { type = string }

locals { name = "three-tier-${var.env}" }
