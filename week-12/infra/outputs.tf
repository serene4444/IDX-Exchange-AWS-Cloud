output "app_url" {
  description = "Production URL (ALB listener :80). Stable across deploys."
  value       = "http://${aws_lb.app.dns_name}"
}

output "test_url" {
  description = "Blue/green test listener (:8080, my IP only): the green version before cutover."
  value       = "http://${aws_lb.app.dns_name}:8080"
}

output "ecr_repository_url" {
  value = aws_ecr_repository.app.repository_url
}

output "db_endpoint" {
  value = aws_db_instance.db.address
}

output "db_secret_arn" {
  description = "Secrets Manager secret holding the RDS password (RDS-managed). The ARN isn't secret; the value is."
  value       = local.db_secret_arn
}

output "seed_run_task" {
  description = "Run the one-off seed task (Git Bash)."
  value = join(" ", [
    "aws ecs run-task --cluster ${aws_ecs_cluster.main.name}",
    "--task-definition ${aws_ecs_task_definition.seed.family} --launch-type FARGATE",
    "--network-configuration 'awsvpcConfiguration={subnets=[${join(",", module.vpc.private_subnets)}],securityGroups=[${aws_security_group.tasks.id}],assignPublicIp=DISABLED}'",
  ])
}

output "role_arn" {
  description = "Must match ROLE_ARN in .github/workflows/deploy.yml"
  value       = aws_iam_role.github_deploy.arn
}
