data "terraform_remote_state" "core" {
  backend = "s3"
  config = {
    bucket = var.state_bucket
    key    = "${var.env}/core.tfstate"
    region = var.region
  }
}

locals { core = data.terraform_remote_state.core.outputs }

resource "aws_s3_object" "playbook" {
  bucket = local.core.artifacts_bucket
  key    = "ansible/site.yml"
  source = "${path.module}/ansible/site.yml"
  etag   = filemd5("${path.module}/ansible/site.yml")
}

# SSM runs the playbook on current instances and on new ones from autoscaling.
resource "aws_ssm_association" "app" {
  name             = "AWS-ApplyAnsiblePlaybooks"
  association_name = "${local.name}-config"

  targets {
    key    = "tag:Role"
    values = ["${local.name}-app"]
  }

  parameters = {
    SourceType          = "S3"
    SourceInfo          = jsonencode({ path = "https://s3.${var.region}.amazonaws.com/${local.core.artifacts_bucket}/ansible/" })
    InstallDependencies = "False"
    PlaybookFile        = "site.yml"
    ExtraVariables      = "app_env=${var.env} db_host=${local.core.db_endpoint} config_version=${aws_s3_object.playbook.etag}"
    Check               = "False"
    Verbose             = "-v"
  }
}
