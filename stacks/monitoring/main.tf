data "terraform_remote_state" "core" {
  backend = "s3"
  config = {
    bucket = var.state_bucket
    key    = "${var.env}/core.tfstate"
    region = var.region
  }
}

variable "alert_email" {
  type    = string
  default = ""
}

locals {
  core = data.terraform_remote_state.core.outputs
  alarms = {
    app-cpu-high = { ns = "AWS/EC2", metric = "CPUUtilization", stat = "Average", limit = 80,
    dims = { AutoScalingGroupName = local.core.asg_name } }
    alb-5xx = { ns = "AWS/ApplicationELB", metric = "HTTPCode_Target_5XX_Count", stat = "Sum", limit = 10,
    dims = { LoadBalancer = local.core.alb_arn_suffix } }
    unhealthy-hosts = { ns = "AWS/ApplicationELB", metric = "UnHealthyHostCount", stat = "Maximum", limit = 0,
    dims = { LoadBalancer = local.core.alb_arn_suffix, TargetGroup = local.core.tg_arn_suffix } }
    db-cpu-high = { ns = "AWS/RDS", metric = "CPUUtilization", stat = "Average", limit = 80,
    dims = { DBInstanceIdentifier = local.core.db_id } }
  }
}

resource "aws_sns_topic" "alerts" { name = "${local.name}-alerts" }

resource "aws_sns_topic_subscription" "email" {
  count     = var.alert_email == "" ? 0 : 1
  topic_arn = aws_sns_topic.alerts.arn
  protocol  = "email"
  endpoint  = var.alert_email
}

resource "aws_cloudwatch_metric_alarm" "this" {
  for_each            = local.alarms
  alarm_name          = "${local.name}-${each.key}"
  namespace           = each.value.ns
  metric_name         = each.value.metric
  statistic           = each.value.stat
  threshold           = each.value.limit
  dimensions          = each.value.dims
  comparison_operator = "GreaterThanThreshold"
  period              = 300
  evaluation_periods  = 2
  treat_missing_data  = "notBreaching"
  alarm_actions       = [aws_sns_topic.alerts.arn]
}

resource "aws_cloudwatch_dashboard" "this" {
  dashboard_name = local.name
  dashboard_body = jsonencode({
    widgets = [for i, k in keys(local.alarms) : {
      type = "metric", x = (i % 2) * 12, y = floor(i / 2) * 6, width = 12, height = 6
      properties = {
        title  = k
        region = var.region
        stat   = local.alarms[k].stat
        period = 300
        metrics = [concat([local.alarms[k].ns, local.alarms[k].metric],
        flatten([for n, v in local.alarms[k].dims : [n, v]]))]
      }
    }]
  })
}
