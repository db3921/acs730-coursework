# Task 5 - one health signal for the deployed application.
#
# Signal: a Route 53 health check that requests GET /healthz on the app's
# public endpoint, i.e. the same answer the pipeline's smoke test wants. Route 53
# publishes HealthCheckStatus (1 = healthy, 0 = unhealthy) to CloudWatch once a
# minute, in us-east-1 only, so the alarm's period is 60 seconds and this
# configuration's region defaults to us-east-1.

variable "app_health_fqdn" {
  description = "Public DNS name the application is reached on (e.g. the load balancer in front of the nodes). No default: it must be supplied."
  type        = string
}

variable "app_health_port" {
  description = "Port the public endpoint serves the app on."
  type        = number
  default     = 30080
}

data "aws_caller_identity" "current" {}

resource "aws_route53_health_check" "app" {
  fqdn              = var.app_health_fqdn
  port              = var.app_health_port
  type              = "HTTP"
  resource_path     = "/healthz"
  request_interval  = 30
  failure_threshold = 3

  tags = merge(local.common_tags, {
    Name = "${var.project}-healthz"
  })
}

# The topic is encrypted with a customer-managed, rotated key (tfsec rates an
# unencrypted topic, or one on the AWS-managed key, HIGH). CloudWatch must be
# allowed to use the key, or it cannot publish the alarm to the topic.
resource "aws_kms_key" "alerts" {
  description         = "${var.project} alarm notifications"
  enable_key_rotation = true

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "AccountAdministersTheKey"
        Effect    = "Allow"
        Principal = { AWS = "arn:aws:iam::${data.aws_caller_identity.current.account_id}:root" }
        Action    = "kms:*"
        Resource  = "*"
      },
      {
        Sid       = "CloudWatchMayPublishEncryptedAlarms"
        Effect    = "Allow"
        Principal = { Service = "cloudwatch.amazonaws.com" }
        Action    = ["kms:GenerateDataKey*", "kms:Decrypt"]
        Resource  = "*"
      }
    ]
  })

  tags = local.common_tags
}

resource "aws_sns_topic" "alerts" {
  name              = "${var.project}-alerts"
  kms_master_key_id = aws_kms_key.alerts.arn

  tags = local.common_tags
}

resource "aws_cloudwatch_metric_alarm" "app_unhealthy" {
  alarm_name        = "${var.project}-app-unhealthy"
  alarm_description = "GET /healthz on the public endpoint has failed for 3 consecutive minutes."

  namespace   = "AWS/Route53"
  metric_name = "HealthCheckStatus"
  dimensions = {
    HealthCheckId = aws_route53_health_check.app.id
  }
  statistic = "Minimum"

  # Route 53 publishes this metric every 60 seconds.
  period              = 60
  evaluation_periods  = 3
  datapoints_to_alarm = 3
  comparison_operator = "LessThanThreshold"
  threshold           = 1

  # No data means the health check itself stopped reporting; an app nobody
  # can measure is treated as down, not as fine.
  treat_missing_data = "breaching"

  alarm_actions = [aws_sns_topic.alerts.arn]
  ok_actions    = [aws_sns_topic.alerts.arn]

  tags = local.common_tags
}

output "alerts_topic_arn" {
  description = "SNS topic the app-unhealthy alarm notifies."
  value       = aws_sns_topic.alerts.arn
}
