terraform {
  required_version = ">= 1.5.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.0"
    }
  }
}

provider "aws" {
  region = var.aws_region
}

locals {
  project_name = var.project_name
}

data "aws_caller_identity" "current" {}

########################
# Random secrets (no hardcode)
########################

resource "random_password" "db_password" {
  length  = 24
  special = true
}

resource "random_password" "django_secret_key" {
  length  = 50
  special = true
}

########################
# ECR – image repository
########################

resource "aws_ecr_repository" "app" {
  name                 = "${local.project_name}-repo"
  image_tag_mutability = "MUTABLE"

  image_scanning_configuration {
    scan_on_push = true
  }

  tags = {
    Project = local.project_name
  }
}

########################
# Default VPC + subnets (demo üçün)
########################

data "aws_default_vpc" "default" {}

data "aws_subnets" "default" {
  filter {
    name   = "vpc-id"
    values = [data.aws_default_vpc.default.id]
  }
}

resource "aws_db_subnet_group" "db" {
  name       = "${local.project_name}-db-subnets"
  subnet_ids = slice(data.aws_subnets.default.ids, 0, 2)

  tags = {
    Name    = "${local.project_name}-db-subnets"
    Project = local.project_name
  }
}

########################
# Security Group for Postgres
########################

resource "aws_security_group" "db" {
  name        = "${local.project_name}-db-sg"
  description = "Allow PostgreSQL access (demo – open to world)"
  vpc_id      = data.aws_default_vpc.default.id

  # ❗ Demo üçün: 0.0.0.0/0. Prod-da daraltmaq lazımdır.
  ingress {
    from_port   = 5432
    to_port     = 5432
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name    = "${local.project_name}-db-sg"
    Project = local.project_name
  }
}

########################
# RDS PostgreSQL (demo config)
########################

resource "aws_db_instance" "postgres" {
  identifier = "${local.project_name}-db"

  engine         = "postgres"
  engine_version = "16.1"

  instance_class = "db.t3.micro"

  username = var.db_username
  password = random_password.db_password.result
  db_name  = var.db_name

  allocated_storage = 20
  storage_type      = "gp2"

  publicly_accessible     = true   # demo
  skip_final_snapshot     = true
  backup_retention_period = 0

  vpc_security_group_ids = [aws_security_group.db.id]
  db_subnet_group_name   = aws_db_subnet_group.db.name

  deletion_protection = false

  tags = {
    Name    = "${local.project_name}-db"
    Project = local.project_name
  }
}

########################
# SSM parameters – bütün config buradadır
########################

# Django SECRET_KEY (SecureString)
resource "aws_ssm_parameter" "django_secret_key" {
  name  = "/${local.project_name}/DJANGO_SECRET_KEY"
  type  = "SecureString"
  value = random_password.django_secret_key.result

  tags = {
    Project = local.project_name
  }
}

# DB configs (non-secret və secret)
resource "aws_ssm_parameter" "db_name" {
  name  = "/${local.project_name}/DB_NAME"
  type  = "String"
  value = var.db_name
}

resource "aws_ssm_parameter" "db_user" {
  name  = "/${local.project_name}/DB_USER"
  type  = "String"
  value = var.db_username
}

resource "aws_ssm_parameter" "db_password" {
  name  = "/${local.project_name}/DB_PASSWORD"
  type  = "SecureString"
  value = random_password.db_password.result
}

resource "aws_ssm_parameter" "db_host" {
  name  = "/${local.project_name}/DB_HOST"
  type  = "String"
  value = aws_db_instance.postgres.address
}

resource "aws_ssm_parameter" "db_port" {
  name  = "/${local.project_name}/DB_PORT"
  type  = "String"
  value = tostring(aws_db_instance.postgres.port)
}

resource "aws_ssm_parameter" "debug" {
  name  = "/${local.project_name}/DEBUG"
  type  = "String"
  value = "False"
}

resource "aws_ssm_parameter" "allowed_hosts" {
  name  = "/${local.project_name}/ALLOWED_HOSTS"
  type  = "String"
  value = "*"
}

########################
# IAM role – App Runner ECR access
########################

resource "aws_iam_role" "apprunner_ecr_access" {
  name = "${local.project_name}-apprunner-ecr-access"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Principal = {
        Service = "build.apprunner.amazonaws.com"
      }
      Action = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy_attachment" "apprunner_ecr_access" {
  role       = aws_iam_role.apprunner_ecr_access.name
  policy_arn = "arn:aws:iam::aws:policy/AWSAppRunnerServicePolicyForECRAccess"
}

########################
# IAM role – App Runner instance (kodun AWS API çağıranda və SSM oxuyanda istifadə etdiyi rol)
########################
# instance_role_arn App Runner servisinə kod üçün icazələri verir :contentReference[oaicite:2]{index=2}  

resource "aws_iam_role" "apprunner_instance" {
  name = "${local.project_name}-apprunner-instance-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Principal = {
        Service = "tasks.apprunner.amazonaws.com"
      }
      Action = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy" "apprunner_instance_ssm" {
  role = aws_iam_role.apprunner_instance.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = [
          "ssm:GetParameter",
          "ssm:GetParameters",
          "ssm:GetParametersByPath"
        ]
        Resource = [
          aws_ssm_parameter.django_secret_key.arn,
          aws_ssm_parameter.db_name.arn,
          aws_ssm_parameter.db_user.arn,
          aws_ssm_parameter.db_password.arn,
          aws_ssm_parameter.db_host.arn,
          aws_ssm_parameter.db_port.arn,
          aws_ssm_parameter.debug.arn,
          aws_ssm_parameter.allowed_hosts.arn
        ]
      }
    ]
  })
}

########################
# App Runner service – ECR + SSM secrets
########################
# runtime_environment_secrets mapində value SSM param ARN-dir, env-də isə dəyərin özü olur :contentReference[oaicite:3]{index=3}  

resource "aws_apprunner_service" "app" {
  service_name = "${local.project_name}-service"

  instance_role_arn = aws_iam_role.apprunner_instance.arn

  source_configuration {
    authentication_configuration {
      access_role_arn = aws_iam_role.apprunner_ecr_access.arn
    }

    image_repository {
      image_identifier      = "${aws_ecr_repository.app.repository_url}:${var.apprunner_image_tag}"
      image_repository_type = "ECR"

      image_configuration {
        port = "8000"

        runtime_environment_secrets = {
          DJANGO_SECRET_KEY = aws_ssm_parameter.django_secret_key.arn
          DB_NAME           = aws_ssm_parameter.db_name.arn
          DB_USER           = aws_ssm_parameter.db_user.arn
          DB_PASSWORD       = aws_ssm_parameter.db_password.arn
          DB_HOST           = aws_ssm_parameter.db_host.arn
          DB_PORT           = aws_ssm_parameter.db_port.arn
          DEBUG             = aws_ssm_parameter.debug.arn
          ALLOWED_HOSTS     = aws_ssm_parameter.allowed_hosts.arn
        }
      }
    }

    auto_deployments_enabled = true
  }

  health_check_configuration {
    path                = "/"
    protocol            = "HTTP"
    healthy_threshold   = 1
    unhealthy_threshold = 5
    interval            = 10
    timeout             = 5
  }

  tags = {
    Project = local.project_name
  }
}
