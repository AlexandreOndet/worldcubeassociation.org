# Runs the SQL that signed-in users submit on /database-query against a copy of the developer export.
# Rails invokes it with its task role (see rails.tf), so the database credentials stay here, out of Rails.

data "aws_ssm_parameter" "database_query" {
  for_each = toset(["host", "db_name", "username", "password"])
  name     = "/config/${var.env}/database_query/${each.key}"
}

resource "aws_lambda_function" "database_query" {
  filename         = "./lambda/database_query/database_query.zip"
  function_name    = "${var.name_prefix}-database-query"
  role             = aws_iam_role.database_query_lambda.arn
  handler          = "database_query.lambda_handler"
  runtime          = "ruby4.0"
  source_code_hash = filebase64sha256("./lambda/database_query/database_query.zip")
  # The count and page queries each stop after 30 s (QUERY_TIMEOUT_MS in database_query.rb),
  # and the export date query is instant. DatabaseController#run_query gives up after 80 s, so stay below that.
  timeout = 75
  # Caps how many user queries can load the database at the same time.
  # DatabaseController#run_query tells users to retry when this cap is reached.
  reserved_concurrent_executions = 5
  vpc_config {
    security_group_ids = [var.shared.cluster_security.id]
    subnet_ids         = var.shared.private_subnets[*].id
  }
  environment {
    variables = {
      DB_HOST     = data.aws_ssm_parameter.database_query["host"].value
      DB_PORT     = "3306"
      DB_NAME     = data.aws_ssm_parameter.database_query["db_name"].value
      DB_USERNAME = data.aws_ssm_parameter.database_query["username"].value
      DB_PASSWORD = data.aws_ssm_parameter.database_query["password"].value
    }
  }
}

resource "aws_iam_role" "database_query_lambda" {
  name = "${var.name_prefix}-database-query-lambda"

  assume_role_policy = jsonencode({
    Version = "2012-10-17",
    Statement = [
      {
        Action = "sts:AssumeRole",
        Effect = "Allow",
        Principal = {
          Service = "lambda.amazonaws.com"
        }
      }
    ]
  })
}

resource "aws_iam_role_policy_attachment" "database_query_lambda_vpc" {
  role       = aws_iam_role.database_query_lambda.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaVPCAccessExecutionRole"
}
