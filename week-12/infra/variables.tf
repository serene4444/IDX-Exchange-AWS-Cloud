# Your public IP (x.x.x.x/32). Only this IP can reach the ALB's TEST listener (:8080),
# which serves the not-yet-live "green" version during a blue/green deployment.
variable "my_ip" {
  type = string
}

# Where CloudWatch alarms are emailed. Passed at apply time, so it isn't committed to the repo.
variable "alert_email" {
  type = string
}

# GitHub OIDC "sub" format (Week 10 Debug Lab): owner@id/repo@id.
variable "github_repo" {
  type    = string
  default = "serene4444@145931132/IDX-Exchange-AWS-Cloud@1384363457"
}

# The app's desired task count: 2 = one per AZ.
variable "desired_count" {
  type    = number
  default = 2
}
