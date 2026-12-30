data "terraform_remote_state" "iam" {
  backend = "s3"
  config = {
    bucket = var.state_bucket
    key    = "${var.env}/iam.tfstate"
    region = var.region
  }
}

data "terraform_remote_state" "net" {
  backend = "s3"
  config = {
    bucket = var.state_bucket
    key    = "${var.env}/networking.tfstate"
    region = var.region
  }
}

locals {
  net  = data.terraform_remote_state.net.outputs
  prod = var.env == "prod"

  # Sizing for each environment: change values here
  size = {
    dev  = { instance = "t3.micro", min = 1, max = 2, db = "db.t4g.micro", backups = 1 }
    qa   = { instance = "t3.small", min = 1, max = 3, db = "db.t4g.small", backups = 3 }
    prod = { instance = "t3.medium", min = 2, max = 6, db = "db.t4g.medium", backups = 7 }
  }[var.env]
}

data "aws_ssm_parameter" "ami" {
  name = "/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64"
}

resource "aws_s3_bucket" "artifacts" {
  bucket_prefix = "${local.name}-artifacts-"
  force_destroy = true
}

# Web tier
resource "aws_lb" "web" {
  name            = local.name
  subnets         = local.net.public_subnets
  security_groups = [local.net.alb_sg]
}

resource "aws_lb_target_group" "app" {
  name     = local.name
  port     = 80
  protocol = "HTTP"
  vpc_id   = local.net.vpc_id
  health_check { path = "/health" }
}

resource "aws_lb_listener" "http" {
  load_balancer_arn = aws_lb.web.arn
  port              = 80
  protocol          = "HTTP"
  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.app.arn
  }
}

# App tier
resource "aws_launch_template" "app" {
  name_prefix            = "${local.name}-"
  image_id               = data.aws_ssm_parameter.ami.value
  instance_type          = local.size.instance
  vpc_security_group_ids = [local.net.app_sg]
  iam_instance_profile { arn = data.terraform_remote_state.iam.outputs.instance_profile_arn }
  metadata_options { http_tokens = "required" }
  user_data = base64encode(<<-EOT
    #!/bin/bash
    dnf install -y nginx ansible-core
    echo ok > /usr/share/nginx/html/health
    systemctl enable --now nginx
  EOT
  )
}

resource "aws_autoscaling_group" "app" {
  name                = "${local.name}-app"
  min_size            = local.size.min
  max_size            = local.size.max
  vpc_zone_identifier = local.net.app_subnets
  target_group_arns   = [aws_lb_target_group.app.arn]
  health_check_type   = "ELB"

  health_check_grace_period = 300

  launch_template {
    id      = aws_launch_template.app.id
    version = aws_launch_template.app.latest_version
  }
  instance_refresh { strategy = "Rolling" }
  tag {
    key                 = "Role"
    value               = "${local.name}-app"
    propagate_at_launch = true
  }
}

resource "aws_autoscaling_policy" "cpu" {
  name                   = "cpu-60"
  autoscaling_group_name = aws_autoscaling_group.app.name
  policy_type            = "TargetTrackingScaling"
  target_tracking_configuration {
    predefined_metric_specification { predefined_metric_type = "ASGAverageCPUUtilization" }
    target_value = 60
  }
}

# Data tier
resource "aws_db_subnet_group" "this" {
  name       = local.name
  subnet_ids = local.net.data_subnets
}

resource "aws_db_instance" "this" {
  identifier                  = local.name
  engine                      = "postgres"
  engine_version              = "16"
  instance_class              = local.size.db
  allocated_storage           = 20
  storage_encrypted           = true
  db_name                     = "appdb"
  username                    = "appadmin"
  manage_master_user_password = true
  db_subnet_group_name        = aws_db_subnet_group.this.name
  vpc_security_group_ids      = [local.net.db_sg]
  multi_az                    = local.prod
  backup_retention_period     = local.size.backups
  deletion_protection         = local.prod
  skip_final_snapshot         = !local.prod
  final_snapshot_identifier   = local.prod ? "${local.name}-final" : null
}

output "alb_dns" { value = aws_lb.web.dns_name }
output "alb_arn_suffix" { value = aws_lb.web.arn_suffix }
output "tg_arn_suffix" { value = aws_lb_target_group.app.arn_suffix }
output "asg_name" { value = aws_autoscaling_group.app.name }
output "db_id" { value = aws_db_instance.this.identifier }
output "db_endpoint" { value = aws_db_instance.this.address }
output "artifacts_bucket" { value = aws_s3_bucket.artifacts.bucket }

# App may read only its own database secret
resource "aws_iam_role_policy" "db_secret" {
  name = "read-db-secret"
  role = data.terraform_remote_state.iam.outputs.app_role_name
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = "secretsmanager:GetSecretValue"
      Resource = aws_db_instance.this.master_user_secret[0].secret_arn
    }]
  })
}
