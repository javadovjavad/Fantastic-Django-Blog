variable "aws_region" {
  description = "AWS region"
  type        = string
  default     = "us-east-1"
}

variable "project_name" {
  description = "Project short name (used in resource names)"
  type        = string
  default     = "fantastic-django-blog"
}

variable "db_username" {
  description = "Postgres username (non-secret)"
  type        = string
  default     = "django_user"
}

variable "db_name" {
  description = "Postgres database name (non-secret)"
  type        = string
  default     = "django_db"
}

variable "apprunner_image_tag" {
  description = "Tag of the image in ECR that App Runner should run (e.g. latest or prod)"
  type        = string
  default     = "prod"
}
