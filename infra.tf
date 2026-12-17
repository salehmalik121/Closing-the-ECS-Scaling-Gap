

resource "aws_vpc" "ecs-test-vpc" {
  cidr_block = "10.1.0.0/16"
}

resource "aws_subnet" "ecs-test-subnet-1a" {
  vpc_id                  = aws_vpc.ecs-test-vpc.id
  cidr_block              = "10.1.1.0/24"
  availability_zone       = "us-east-1a"
  map_public_ip_on_launch = true
}

resource "aws_subnet" "ecs-test-subnet-1b" {
  vpc_id                  = aws_vpc.ecs-test-vpc.id
  cidr_block              = "10.1.2.0/24"
  availability_zone       = "us-east-1b"
  map_public_ip_on_launch = true
}

resource "aws_internet_gateway" "ecs-test-igw" {
  vpc_id = aws_vpc.ecs-test-vpc.id
}

resource "aws_route_table" "ecs-test-rt" {
  vpc_id = aws_vpc.ecs-test-vpc.id
  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.ecs-test-igw.id
  }
}

resource "aws_route_table_association" "ecs-test-rt-assoc-1a" {
  subnet_id      = aws_subnet.ecs-test-subnet-1a.id
  route_table_id = aws_route_table.ecs-test-rt.id
}

resource "aws_route_table_association" "ecs-test-rt-assoc-1b" {
  subnet_id      = aws_subnet.ecs-test-subnet-1b.id
  route_table_id = aws_route_table.ecs-test-rt.id
}

resource "aws_default_route_table" "ecs-test-default-rt" {
  default_route_table_id = aws_vpc.ecs-test-vpc.default_route_table_id
}

resource "aws_security_group" "ecs-test-sg" {
  name        = "ecs-test-sg"
  description = "Security group for ECS test"
  vpc_id      = aws_vpc.ecs-test-vpc.id
  
  // limit ingress to only port 80 and no egress rules
  ingress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

}

// ECR

resource "aws_ecr_repository" "ecs-test-repo" {
  name                 = "case-study/ecs-repo"
  image_tag_mutability = "MUTABLE"
}

// push the image to ECR via shell script

// -ECS


// --task definition

resource "aws_iam_role" "ecs-task-execution-role" {
  name = "ecs-task-execution-role"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Action = "sts:AssumeRole"
        Effect = "Allow"
        Sid    = ""
        Principal = {
          Service = "ecs-tasks.amazonaws.com"
        }
      },
    ]
  })
}

resource "aws_iam_role_policy_attachment" "ecs-task-execution-role-attachment" {
  role       = aws_iam_role.ecs-task-execution-role.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonECSTaskExecutionRolePolicy"
}

resource "aws_ecs_task_definition" "ecs-test-task" {
  family = "ecs-test-task"
  requires_compatibilities = ["EC2"]
  runtime_platform {
    operating_system_family = "LINUX"
    cpu_architecture        = "X86_64"
  }
  network_mode = "awsvpc"
  cpu         = "512"
  memory      = "256"
  execution_role_arn = aws_iam_role.ecs-task-execution-role.arn
  container_definitions = jsonencode([
    {
      name      = "ecs-test-container"
      image     = "${aws_ecr_repository.ecs-test-repo.repository_url}:latest"
      cpu       = 512
      memoryReservation = 200
      memory    = 256
      essential = true
      portMappings = [
        {
          containerPort = 3000
          hostPort      = 3000
        }
      ]
    }
  ])
}

// --Launch Template

data "aws_ssm_parameter" "ecs_ami" {
  name = "/aws/service/ecs/optimized-ami/amazon-linux-2023/recommended/image_id"
}

output "aws_ssm_parameter_value" {
  value = data.aws_ssm_parameter.ecs_ami.value
  sensitive = true
} 

resource "aws_iam_role" "ecs-instance-role" {
  name = "ecs-instance-role"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Action = "sts:AssumeRole"
        Effect = "Allow"
        Sid    = ""
        Principal = {
          Service = "ec2.amazonaws.com"
        }
      },
    ]
  })
}

resource "aws_iam_role_policy_attachment" "ecs_instance" {
  role       = aws_iam_role.ecs-instance-role.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonEC2ContainerServiceforEC2Role"
}

resource "aws_iam_instance_profile" "ecs-instance-profile" {
  name = "ecs-instance-profile"
  role = aws_iam_role.ecs-instance-role.name
}



// TODO: remove hardcoded AMI ID and use the latest ECS optimized AMI for the region
resource "aws_launch_template" "ecs-test-launch-template" {
  name_prefix   = "ecs-test-launch-template-"
  image_id      = data.aws_ssm_parameter.ecs_ami.value
  instance_type = "t3.micro"

  vpc_security_group_ids = [aws_security_group.ecs-test-sg.id]

  iam_instance_profile {
    arn = aws_iam_instance_profile.ecs-instance-profile.arn
  }

  user_data = base64encode(<<-EOF
              #!/bin/bash
              echo ECS_CLUSTER=${aws_ecs_cluster.ecs-test-cluster.name} >> /etc/ecs/ecs.config
              EOF
            )
}


// Cluster

resource "aws_ecs_cluster" "ecs-test-cluster" {
  name = "ecs-test-cluster"

  setting {
    name  = "containerInsights"
    value = "enhanced"
  }

}


// capacity provider

resource "aws_placement_group" "ecs-test-placement-group" {
  name     = "ecs-test-placement-group"
  strategy = "spread"
}

resource "aws_autoscaling_group" "ecs-test-asg" {
  name                      = "ecs-test-asg"
  max_size                  = 5
  min_size                  = 1
  health_check_type         = "EC2"
  desired_capacity          = 1
  force_delete              = true
  placement_group           = aws_placement_group.ecs-test-placement-group.id
  vpc_zone_identifier       = [aws_subnet.ecs-test-subnet-1a.id, aws_subnet.ecs-test-subnet-1b.id]
  protect_from_scale_in     = true
  launch_template {
    id      = aws_launch_template.ecs-test-launch-template.id
    version = "$Latest"
  }

  tag {
    key                 = "AmazonECSManaged"
    value               = "true"
    propagate_at_launch = true
  }

  lifecycle {
    ignore_changes = [desired_capacity]
  }

}


resource "aws_ecs_capacity_provider" "ec2-capacity-provider" {
  name = "ec2-capacity-provider"

  auto_scaling_group_provider {
    auto_scaling_group_arn         = aws_autoscaling_group.ecs-test-asg.arn
    managed_termination_protection = "ENABLED"

    managed_scaling {
      maximum_scaling_step_size = 1000
      minimum_scaling_step_size = 1
      status                    = "ENABLED"
      target_capacity           = 100
    }
  }
}


resource "aws_ecs_cluster_capacity_providers" "ecs-test-cluster-capacity-providers" {
  cluster_name = aws_ecs_cluster.ecs-test-cluster.name

  capacity_providers = [aws_ecs_capacity_provider.ec2-capacity-provider.name]

  lifecycle {
    replace_triggered_by = [ aws_ecs_capacity_provider.ec2-capacity-provider ]
  }
}


// Services

resource "aws_lb" "ecs-test-lb" {
  name               = "ecs-test-lb"
  internal           = false
  load_balancer_type = "application"
  security_groups    = [aws_security_group.ecs-test-sg.id]
  subnets            = [aws_subnet.ecs-test-subnet-1a.id, aws_subnet.ecs-test-subnet-1b.id]

  enable_deletion_protection = true
}

resource "aws_lb_target_group" "ecs-test-tg" {
  name        = "ecs-test-tg"
  port        = 3000
  protocol    = "HTTP"
  target_type = "ip"   # required for Fargate / awsvpc
  vpc_id      = aws_vpc.ecs-test-vpc.id

  health_check {
    path = "/health"   # whatever your app exposes
  }
}

resource "aws_lb_listener" "front_end" {
  load_balancer_arn =  aws_lb.ecs-test-lb.arn
  port              = "80"
  protocol          = "HTTP"
  default_action {
    type = "forward"

    forward {
      target_group {
        arn    = aws_lb_target_group.ecs-test-tg.arn
        weight = 100
      }
    }
  }
}

resource "aws_appautoscaling_target" "ecs-test-scaling-target" {
  service_namespace  = "ecs"
  scalable_dimension = "ecs:service:DesiredCount"
  resource_id        = "service/${aws_ecs_cluster.ecs-test-cluster.name}/${aws_ecs_service.ecs-test-service.name}"
  min_capacity       = 1
  max_capacity       = 10
}

resource "aws_appautoscaling_policy" "cpu" {
  name               = "cpu-step-scaling-policy"
  policy_type        = "StepScaling"
  service_namespace  = aws_appautoscaling_target.ecs-test-scaling-target.service_namespace
  scalable_dimension = aws_appautoscaling_target.ecs-test-scaling-target.scalable_dimension
  resource_id        = aws_appautoscaling_target.ecs-test-scaling-target.resource_id

  step_scaling_policy_configuration {
    adjustment_type         = "ChangeInCapacity"
    cooldown                = 60
    metric_aggregation_type = "Average"

    step_adjustment {
      scaling_adjustment = 1
      metric_interval_lower_bound = 0
    }
  }
}

// create alarm for scaling policy in which scaling action will aws autoscaling policy arn
resource "aws_cloudwatch_metric_alarm" "two-of-two-Alarm" {
  alarm_name          = "2of2-Alarm"
  comparison_operator = "GreaterThanOrEqualToThreshold"
  evaluation_periods  = 3
  datapoints_to_alarm = 2
  metric_name         = "CPUUtilization"
  namespace           = "AWS/ECS"
  period              = 60
  statistic           = "Average"
  threshold           = 55

  dimensions = {
    ClusterName = aws_ecs_cluster.ecs-test-cluster.name
    ServiceName = aws_ecs_service.ecs-test-service.name
  }

  alarm_description = "This metric monitors ecs cpu utilization"
  alarm_actions     = [aws_appautoscaling_policy.cpu.arn]
}



resource "aws_ecs_service" "ecs-test-service" {
  name            = "ecs-test-service"
  cluster         = aws_ecs_cluster.ecs-test-cluster.id
  task_definition = aws_ecs_task_definition.ecs-test-task.arn
  desired_count   = 1

  capacity_provider_strategy {
    capacity_provider = aws_ecs_capacity_provider.ec2-capacity-provider.name
    weight            = 1
    base              = 0
  }

  load_balancer {
    target_group_arn = aws_lb_target_group.ecs-test-tg.arn
    container_name = "ecs-test-container"
    container_port = 3000
  }

  network_configuration {
    subnets         = [aws_subnet.ecs-test-subnet-1a.id, aws_subnet.ecs-test-subnet-1b.id]
    security_groups = [aws_security_group.ecs-test-sg.id]
    assign_public_ip = false
  }

  deployment_controller {
    type = "ECS"
  }

  ordered_placement_strategy {
    type  = "binpack"
    field = "cpu"
  }

  depends_on = [aws_ecs_cluster_capacity_providers.ecs-test-cluster-capacity-providers]
}


// one instance was not deleteing due to which subnet was not getting deleted. So added this to delete the instance before deleting the ASG
// service stuck in draining 
// IGW also stuck in deleting state due to which VPC was not getting deleted. So added this to delete the IGW before deleting the VPC
// modify EMI
// Cannot ping google.com from the instance. So added this to modify the EMI to use the latest ECS optimized AMI for the region
// why last iteration on console was working but not working on terraform. changes i made main VPC, DNS resolution set to true, DNS hostnames set to true, IGW attached to route table default one, route table associated with subnets, security group allowing ingress and egress traffic. Also added the latest ECS optimized AMI for the region.