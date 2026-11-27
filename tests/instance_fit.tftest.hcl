# The task (imgproxy plus the OTEL sidecar) must fit the instance type. ECS gives a node 1024 CPU units per
# vCPU; a task that needs more is never placed and stays in PROVISIONING, so the plan has to fail instead.
mock_provider "aws" {
  # Roomy by default; the runs below override the node type they are about.
  mock_data "aws_ec2_instance_type" {
    defaults = {
      default_vcpus = 2
      memory_size   = 4096
    }
  }
}

variables {
  vpc_id     = "vpc-12345678"
  subnet_ids = ["subnet-aaa111", "subnet-bbb222"]

  insecure            = true
  allow_insecure_http = true
}

# c6g.medium, the default instance type: 1 vCPU, 2 GiB
run "monitoring_does_not_fit_one_vcpu_by_default" {
  command = plan

  variables {
    enable_monitoring = true
  }

  override_data {
    target = data.aws_ec2_instance_type.nodes["c6g.medium"]
    values = {
      default_vcpus = 1
      memory_size   = 2048
    }
  }

  # cpu = 1 (1024 units) + 256 for the sidecar = 1280 > 1024
  expect_failures = [aws_ecs_cluster.main]
}

run "monitoring_fits_one_vcpu_with_smaller_cpu" {
  command = plan

  variables {
    enable_monitoring = true
    cpu               = 0.5
  }

  override_data {
    target = data.aws_ec2_instance_type.nodes["c6g.medium"]
    values = {
      default_vcpus = 1
      memory_size   = 2048
    }
  }

  assert {
    condition     = length(local.undersized_instance_types) == 0
    error_message = "cpu = 0.5 plus the sidecar (768 units) must fit a 1 vCPU instance"
  }
}

run "without_monitoring_default_cpu_fits_one_vcpu" {
  command = plan

  override_data {
    target = data.aws_ec2_instance_type.nodes["c6g.medium"]
    values = {
      default_vcpus = 1
      memory_size   = 2048
    }
  }

  assert {
    condition     = length(local.undersized_instance_types) == 0
    error_message = "cpu = 1 without the sidecar (1024 units) must fit a 1 vCPU instance"
  }
}

run "monitoring_fits_a_larger_instance" {
  command = plan

  variables {
    enable_monitoring = true
    instance_type     = "c6g.large"
  }

  override_data {
    target = data.aws_ec2_instance_type.nodes["c6g.large"]
    values = {
      default_vcpus = 2
      memory_size   = 4096
    }
  }

  assert {
    condition     = length(local.undersized_instance_types) == 0
    error_message = "A 2 vCPU instance must fit cpu = 1 plus the sidecar"
  }
}

# Every type of the Spot pool can be launched, so every one of them has to fit.
run "spot_pool_type_too_small" {
  command = plan

  variables {
    spot                = true
    spot_instance_types = ["c7g.medium"]
    enable_monitoring   = true
    instance_type       = "c6g.large"
  }

  override_data {
    target = data.aws_ec2_instance_type.nodes["c6g.large"]
    values = {
      default_vcpus = 2
      memory_size   = 4096
    }
  }

  override_data {
    target = data.aws_ec2_instance_type.nodes["c7g.medium"]
    values = {
      default_vcpus = 1
      memory_size   = 2048
    }
  }

  expect_failures = [aws_ecs_cluster.main]
}

# The Spot pool is not looked up (and not checked) when spot = false.
run "spot_pool_ignored_without_spot" {
  command = plan

  variables {
    spot                = false
    spot_instance_types = ["c7g.medium"]
  }

  assert {
    condition     = toset(keys(data.aws_ec2_instance_type.nodes)) == toset(["c6g.medium"])
    error_message = "Only instance_type must be checked when spot = false"
  }
}
