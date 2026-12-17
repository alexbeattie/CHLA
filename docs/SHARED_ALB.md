# KiNDD shared Application Load Balancer

Django and MCP deploy independently in `us-west-2`. Route each hostname to its own Elastic Beanstalk target group.

| Host | Application | Environment | Target health path |
| --- | --- | --- | --- |
| `api.kinddhelp.com` | `chla-api` | `chla-api-docker2` | `/` |
| `mcp.kinddhelp.org` | `kindd-mcp` | `kindd-mcp-shared` | `/health` |

## Provisioning

Create the standalone ALB from [the CloudFormation template](../infra/kindd-shared-alb.json). Supply the VPC, public subnets across the target availability zones and both issued ACM certificates. Set up listeners on ports 80 and 443. Keep both certificates on the HTTPS listener and set the ALB idle timeout to 300 seconds for streaming MCP calls.

[Enable shared mode when creating each environment](https://docs.aws.amazon.com/elasticbeanstalk/latest/dg/environments-cfg-alb-shared.html). Select the same ALB. Leave Elastic Beanstalk in charge of the environment CNAME rules. CloudFormation owns the public domain rules. After both target groups register, deploy [the host rules](../infra/kindd-host-routes.json) with the listener ARNs, target group ARNs and public hostnames. Check priorities 101 and 102 are free on both listeners. Before retiring one target group, update only its two rules to point at its healthy replacement. Keep the other service’s rules in place. Check each target group is healthy. Keep certificate and listener settings out of both application bundles.

## Cutover and rollback

Record the previous DNS records and deployed version labels. Keep the old environments available while testing. For example, set `ALB_DNS` to the new ALB DNS name and test both routes with their public TLS hostnames before switching DNS.

```bash
curl -fsS --connect-to "api.kinddhelp.com:443:${ALB_DNS}:443" https://api.kinddhelp.com/api/health/
curl -fsS --connect-to "mcp.kinddhelp.org:443:${ALB_DNS}:443" https://mcp.kinddhelp.org/health
```

Verify unauthenticated MCP requests fail and an authenticated client can list tools. Check the existing mobile API URL and regional center lookup. Switch one hostname at a time and repeat the checks through public DNS. If a check fails, restore that hostname’s prior records and recheck the original service.

The [production workflow](../.github/workflows/deploy-production.yml) deploys Django and the frontend. [MCP deploys separately](../kindd_mcp/README.md#deployment). Keep the previous targets until DNS caches expire and the new deployments pass verification.


## Moving the existing Django release

For a parallel copy of an existing release, set the temporary Elastic Beanstalk property `KINDD_VERIFY_SCHEMA_ONLY=1` before deployment. Startup checks for pending migrations and skips the database repair and data imports. Pending migrations stop startup.

To keep that behavior on restarts of this version alone, package the verified bundle with an empty `.verify-schema-only` file at its root. Verify the marker in the deployed version before clearing the temporary property. Confirm the property is absent afterward. Later releases without a marker use the normal migration and import steps. Keep the marker out of source control.
