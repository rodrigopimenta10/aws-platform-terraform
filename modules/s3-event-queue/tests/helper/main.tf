terraform {
  required_version = ">= 1.10"
}

# Test-only helper: drops an object in the bucket and waits for the S3 event message to arrive in the queue, using
# boto3 against Moto (terraform test cannot call SQS itself). It fails the apply, and so the test, if no message
# shows up. Runs only inside terraform test; never part of the module.
variable "bucket_name" { type = string }
variable "queue_url" { type = string }
variable "key" { type = string }
variable "endpoint" { type = string }
variable "python" { type = string }

resource "terraform_data" "drop_and_receive" {
  provisioner "local-exec" {
    command = "${var.python} ${path.module}/drop_and_receive.py ${var.endpoint} ${var.bucket_name} ${var.queue_url} ${var.key}"

    environment = {
      AWS_ACCESS_KEY_ID     = "test"
      AWS_SECRET_ACCESS_KEY = "test"
      AWS_DEFAULT_REGION    = "us-east-1"
    }
  }
}
