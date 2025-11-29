output "ecr_repository_url" {
  description = "ECR repo URL – bura image push edəcəksən"
  value       = aws_ecr_repository.app.repository_url
}

output "apprunner_service_url" {
  description = "App Runner public URL"
  value       = aws_apprunner_service.app.service_url
}

output "db_endpoint" {
  description = "Postgres endpoint (host:port)"
  value       = "${aws_db_instance.postgres.address}:${aws_db_instance.postgres.port}"
}
