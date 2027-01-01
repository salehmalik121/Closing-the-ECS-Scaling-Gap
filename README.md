# Closing-the-ECS-Scaling-Gap

**Article:** [Why ECS Took 8 Minutes to Scale for a 5-Minute Spike](https://builder.aws.com/content/3OIn69Qquzvcj1s6KYM8NloGrex/why-ecs-took-8-minutes-to-scale-for-a-5-minute-spike)

Each branch represents a progressive improvement, following the experiments and findings documented in the article.

## Provision Infrastructure

Run the following commands:

```bash
terraform init
terraform plan
terraform apply
```

## TODO

- The current Terraform configuration does not follow the recommended project structure.
- Reusable Terraform modules will be introduced soon.