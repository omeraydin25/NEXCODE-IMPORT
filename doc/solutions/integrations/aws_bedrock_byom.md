---
stage: Solutions Architecture
group: Solutions Architecture
info: This page is owned by the Solutions Architecture team.
description: Step-by-step guide for deploying GitLab Duo Self-Hosted with AWS Bedrock as a BYOM provider, covering AI Gateway setup, TLS configuration, model assignment, and GitLab Duo Agent Platform flow verification.
title: 'GitLab Duo Self-Hosted: AWS Bedrock BYOM deployment guide'
---

{{< details >}}

- Tier: Premium, Ultimate
- Offering: GitLab Self-Managed

{{< /details >}}

In a regulated environment, your security policy might prohibit public certificates,
broad AWS Identity and Access Management (IAM) policies, or long-lived cloud access keys.
These restrictions break the default setup, and some failures are silent: health checks pass, but requests fail later.

You can connect GitLab Duo Agent Platform to AWS Bedrock as a bring your own model (BYOM) provider, and keep those controls:

- Use a certificate from your organization's certificate authority (CA).
- Limit Bedrock access to the actions the AI Gateway requires.
- Check each connection before developers depend on it.

The deployment uses one EC2 instance that runs GitLab (Docker) and the AI Gateway (Docker Compose) side by side.
AWS Bedrock is the large language model (LLM) provider.
You start with a blank EC2 instance and finish with a working Agent Platform flow.
This setup is suitable for proof-of-concept and evaluation deployments.

For production deployments, see the
[reference architectures](../../administration/reference_architectures/_index.md).

## Prerequisites

Before you start, you need:

| Requirement | Details |
|-------------|---------|
| **AWS account** | With Bedrock access in your target region (`us-east-1` recommended). |
| **EC2 instance** | `t3.xlarge` minimum (4 vCPU, 16 GB RAM). `t3.2xlarge` recommended for production (8 vCPU, 32 GB). |
| **Domain name** | Two DNS records that resolve to your EC2 instance: `gitlab.example.com` and `aigw.example.com`. The records can be public or internal only. |
| **TLS certificate** | A Let's Encrypt certificate, which requires public DNS and inbound port 80, or a certificate from your organization's private CA that covers both hostnames. For a private CA, see [Install a certificate from a private CA](#install-a-certificate-from-a-private-ca). |
| **IAM permissions** | Permission to create an IAM policy and role, to attach the role to the EC2 instance, and to modify the instance metadata options. You create the role in Step 5. |
| **GitLab license** | Premium or Ultimate. Code Suggestions and GitLab Duo Non-Agentic Chat require [GitLab Duo seat assignment](../../subscriptions/subscription-add-ons.md). Agent Platform with an online license (GitLab 18.9 and later) uses [usage-based billing through GitLab Credits](../../subscriptions/gitlab_credits.md) and does not require GitLab Duo Enterprise seats. For Agent Platform with an offline license, contact your GitLab account team about Enterprise License Agreement (ELA) options. |
| **SSH access** | To your EC2 instance. |
| **Security group** | Ports 80, 443, and 8443 open inbound. Port 80 is required only for Let's Encrypt validation. If you use a private CA, you can close port 80. |

## Architecture

```mermaid
%%{init: { "fontFamily": "GitLab Sans" }}%%
flowchart LR
    accTitle: GitLab Duo Self-Hosted with AWS Bedrock architecture
    accDescr: Shows the flow from a browser to GitLab on EC2, which connects to the AI Gateway sidecar, which routes LLM requests to AWS Bedrock.

    A[Browser / IDE] --> B[GitLab EE<br/>Port 443]
    B --> C[AI Gateway<br/>Port 5052 HTTP<br/>Port 50052 gRPC]
    C --> D[AWS Bedrock<br/>Claude / GPT]
```

The AI Gateway runs as a sidecar container alongside GitLab.
The built-in GitLab NGINX proxies HTTPS and gRPC traffic to the AI Gateway.
The AI Gateway then forwards LLM requests to AWS Bedrock.

Port 8443 is required for Agent Platform flows. Agent Platform uses gRPC to communicate
with the GitLab Duo Workflow Service (DWS) in the AI Gateway. The GitLab NGINX
must proxy gRPC TLS on port 8443 to the AI Gateway's gRPC port (50052).

## Step 1: Provision AWS infrastructure

### Launch an EC2 instance

Launch an Ubuntu 22.04 or later instance with:

- **Instance type:** `t3.xlarge` (minimum) or `t3.2xlarge` (recommended)
- **Storage:** 100 GB gp3
- **AMI:** Ubuntu Server 22.04 LTS or 24.04

### Configure the security group

Open these inbound ports:

| Port | Protocol | Source | Purpose |
|------|----------|--------|---------|
| 22 | TCP | Your IP | SSH |
| 80 | TCP | `0.0.0.0/0` | HTTP (Let's Encrypt validation only, not required with a private CA) |
| 443 | TCP | `0.0.0.0/0` | HTTPS (GitLab and AI Gateway proxy) |
| 8443 | TCP | `0.0.0.0/0` | gRPC TLS (Agent Platform flows) |

IDE clients (VS Code, JetBrains) connect directly to port 8443 for Agent Platform
flows. If your users connect through a VPN, you can restrict the source of ports 443 and 8443
to your internal IP ranges instead of `0.0.0.0/0`.

### Install Docker

SSH into your instance and install Docker:

```shell
sudo apt-get update && sudo apt-get upgrade -y

# Install Docker (official method)
curl --fail --silent --show-error --location "https://get.docker.com" | sudo bash

# Install Docker Compose plugin
sudo apt-get install -y docker-compose-plugin

# Verify
sudo docker --version
sudo docker compose version
```

### Set up DNS

Create two A records that resolve to your EC2 instance:

| Record | Type | Value |
|--------|------|-------|
| `gitlab.example.com` | A | Your EC2 IP address (private for internal-only DNS) |
| `aigw.example.com` | A | Your EC2 IP address (private for internal-only DNS) |

Both domains point to the same IP. The GitLab NGINX routes traffic
based on the hostname.

Verify DNS propagation:

```shell
dig gitlab.example.com +short
dig aigw.example.com +short
```

Both commands should return that IP address.

## Step 2: Install GitLab

### Create data directories

```shell
sudo mkdir -p /srv/gitlab/config /srv/gitlab/logs /srv/gitlab/data
```

### Install a certificate from a private CA

If you use Let's Encrypt, skip this section.

Install your certificate before you start GitLab.
The GitLab NGINX uses the same certificate for GitLab and for the AI Gateway proxy.

Run these commands from the directory that holds your certificate files.

To install a certificate from a private CA:

1. Request a certificate from your CA that lists both `gitlab.example.com` and `aigw.example.com`
   as subject alternative names (SANs).
1. Copy the certificate and key to the GitLab configuration directory.
   Name the files `gitlab.example.com.crt` and `gitlab.example.com.key`.
   GitLab NGINX requires these filenames.

   ```shell
   sudo mkdir -p /srv/gitlab/config/ssl /srv/gitlab/config/trusted-certs
   sudo cp gitlab.example.com.crt gitlab.example.com.key /srv/gitlab/config/ssl/
   sudo chmod 600 /srv/gitlab/config/ssl/gitlab.example.com.key
   ```

1. Copy your CA certificate to the trusted certificates directory, so GitLab can connect to the AI Gateway:

   ```shell
   sudo cp internal-ca.crt /srv/gitlab/config/trusted-certs/internal-ca.crt
   ```

1. Add your CA certificate to the EC2 host trust store, so the `curl` and `openssl` checks on the host succeed:

   ```shell
   sudo cp internal-ca.crt /usr/local/share/ca-certificates/internal-ca.crt
   sudo update-ca-certificates
   ```

### Run GitLab

If you use a private CA, before you run the command, replace the three `letsencrypt` lines with
`letsencrypt['enable'] = false;`.
If you only remove the lines, Let's Encrypt stays on, because it is on by default when `external_url` uses `https`.

To install and start GitLab EE with Let's Encrypt:

```shell
sudo docker run --detach \
  --hostname gitlab.example.com \
  --env GITLAB_OMNIBUS_CONFIG="
    external_url 'https://gitlab.example.com';
    letsencrypt['enable'] = true;
    letsencrypt['auto_renew'] = true;
    letsencrypt['contact_emails'] = ['you@example.com'];
    gitlab_rails['gitlab_shell_ssh_port'] = 2222;
  " \
  --publish 443:443 \
  --publish 80:80 \
  --publish 2222:22 \
  --publish 8443:8443 \
  --name gitlab \
  --restart always \
  --volume /srv/gitlab/config:/etc/gitlab \
  --volume /srv/gitlab/logs:/var/log/gitlab \
  --volume /srv/gitlab/data:/var/opt/gitlab \
  --shm-size 256m \
  gitlab/gitlab-ee:latest
```

> [!note]
> The `--publish 8443:8443` flag is required for Agent Platform (gRPC TLS). If you
> omit it, Agent Platform flows fail silently. You cannot add ports to a running
> container. You would need to recreate it.

### Wait for GitLab to start

GitLab takes 3-5 minutes to initialize on first run:

```shell
until curl --silent --fail "https://gitlab.example.com/-/health" > /dev/null 2>&1; do
  echo "Waiting for GitLab to start..."
  sleep 10
done
echo "GitLab is up!"
```

### Set the root password

```shell
sudo docker exec gitlab cat /etc/gitlab/initial_root_password
```

Sign in at `https://gitlab.example.com` with username `root` and the
password from the command output. Change it immediately.

### Apply your license

1. In the upper-right corner, select {{< ui text="Navigation|Admin" >}}.
1. In the left sidebar, select {{< ui text="Admin|Subscription" >}}.
1. Upload your GitLab license file.

## Step 3: Deploy the AI Gateway

### Find the correct image tag

The AI Gateway image is on Docker Hub at `gitlab/model-gateway`.
You must use a version tag that matches your GitLab version.

> [!note]
> There is no `latest` tag. Using `gitlab/model-gateway:latest` fails
> with an image-not-found error.

Tag format: `self-hosted-v{MAJOR}.{MINOR}.{PATCH}-ee`

Check available tags:

```shell
curl --silent "https://hub.docker.com/v2/repositories/gitlab/model-gateway/tags?page_size=10&ordering=last_updated" | \
  python3 -c "import sys,json; [print(t['name'], '  ', t['last_updated'][:10]) for t in json.load(sys.stdin)['results']]"
```

### Generate a JWT signing key

The AI Gateway needs a JWT key to authenticate DWS requests:

```shell
sudo mkdir -p /srv/enterprise-sidecar
sudo openssl genrsa -out /srv/enterprise-sidecar/duo_workflow_jwt.key 2048
```

The AI Gateway requires only this key.
To make key rotation easier, you can also set the other signing and validation keys.
For more information, see [self-hosted AI Gateway](../../install/install_ai_gateway.md).

### Create the environment file

Create `/srv/enterprise-sidecar/.env`.
The file has no AWS access keys, because the AI Gateway uses the IAM role that you attach to the instance in Step 5:

```shell
cat << 'EOF' | sudo tee /srv/enterprise-sidecar/.env
AWS_REGION=us-east-1

# AI Gateway: JWT signing key (for DWS authentication)
AIGW_JWT_SIGNING_KEY=<paste contents of duo_workflow_jwt.key>
EOF
```

Set restrictive permissions on the environment file:

```shell
sudo chmod 600 /srv/enterprise-sidecar/.env
```

To embed the JWT key into the environment file, replace newlines with
literal `\n` so the key fits on a single line:

```shell
JWT_KEY=$(sudo awk '{printf "%s\\n", $0}' /srv/enterprise-sidecar/duo_workflow_jwt.key)
sudo sed -i "s|AIGW_JWT_SIGNING_KEY=.*|AIGW_JWT_SIGNING_KEY=${JWT_KEY}|" /srv/enterprise-sidecar/.env
```

### Create the Docker Compose file

Create `/srv/enterprise-sidecar/docker-compose.yml`:

```yaml
services:
  ai-gateway:
    image: gitlab/model-gateway:self-hosted-v<VERSION>-ee  # Replace <VERSION> with your GitLab version (for example, 18.11.0)
    container_name: ai-gateway
    restart: unless-stopped
    environment:
      AIGW_GITLAB_URL: https://gitlab.example.com
      AIGW_GITLAB_API_URL: https://gitlab.example.com/api/v4/
      DUO_WORKFLOW_SELF_SIGNED_JWT__SIGNING_KEY: ${AIGW_JWT_SIGNING_KEY}
      AWS_REGION: ${AWS_REGION:-us-east-1}
      AIGW_LOGGING__LEVEL: INFO
      DUO_WORKFLOW_LOGGING__LEVEL: INFO
    ports:
      - "5052:5052"
      - "50052:50052"
    deploy:
      resources:
        limits:
          memory: 2048M
        reservations:
          memory: 512M
    healthcheck:
      test: ["CMD", "curl", "--silent", "--fail", "http://localhost:5052/monitoring/healthz"]
      interval: 30s
      timeout: 10s
      retries: 3
      start_period: 30s
```

If you use a private CA, you add a CA bundle to this file in Step 4.

### Start the AI Gateway

```shell
cd /srv/enterprise-sidecar
sudo docker compose up -d
```

### Verify AI Gateway health

```shell
# Check container is running
sudo docker ps | grep ai-gateway

# Check HTTP health endpoint (empty JSON means healthy)
curl --silent "http://localhost:5052/monitoring/healthz"

# Check logs for errors
sudo docker logs ai-gateway --tail 20
```

## Step 4: Configure TLS for the AI Gateway

The AI Gateway needs HTTPS (for Chat and Code Suggestions) and gRPC TLS
(for Agent Platform flows). Use the built-in GitLab NGINX as a reverse proxy,
with the same certificate as GitLab.

If you use a private CA, skip [Add the AI Gateway subdomain to Let's Encrypt](#add-the-ai-gateway-subdomain-to-lets-encrypt).
Complete the NGINX proxy steps, which are the same for both certificate types,
then configure trust for your CA at the end of this step.

### Add the AI Gateway subdomain to Let's Encrypt

Edit the GitLab configuration:

```shell
sudo docker exec -it gitlab editor /etc/gitlab/gitlab.rb
```

Find the `letsencrypt` section and add `alt_names`:

```ruby
letsencrypt['alt_names'] = ['aigw.example.com']
```

If you already have other `alt_names` (like a registry subdomain), add
`aigw.example.com` to the existing array:

```ruby
letsencrypt['alt_names'] = ['registry.example.com', 'aigw.example.com']
```

Renew the certificate to include the new SAN:

```shell
sudo docker exec gitlab gitlab-ctl renew-le-certs
```

Verify the certificate includes the AI Gateway subdomain:

```shell
echo | openssl s_client -connect gitlab.example.com:443 2>/dev/null | \
  openssl x509 -noout -ext subjectAltName
```

You should see `DNS:aigw.example.com` in the output.

### Create the NGINX proxy configuration

Create the proxy configuration file on the host:

```shell
sudo mkdir -p /srv/gitlab/config/nginx
cat << 'NGINX' | sudo tee /srv/gitlab/config/nginx/aigw-proxy.conf
# AI Gateway reverse proxy: HTTPS for HTTP API, gRPC TLS for Agent Platform

# HTTP API: GitLab Duo Chat, Code Suggestions
server {
    listen 443 ssl;
    server_name aigw.example.com;

    ssl_certificate /etc/gitlab/ssl/gitlab.example.com.crt;
    ssl_certificate_key /etc/gitlab/ssl/gitlab.example.com.key;
    ssl_protocols TLSv1.2 TLSv1.3;
    ssl_ciphers HIGH:!aNULL:!MD5;

    location / {
        proxy_pass http://172.17.0.1:5052;
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto https;
        proxy_read_timeout 600s;
        proxy_send_timeout 600s;
    }

    location /monitoring/healthz {
        proxy_pass http://172.17.0.1:5052/monitoring/healthz;
        access_log off;
    }
}

# gRPC TLS: GitLab Duo Agent Platform flows
server {
    listen 8443 ssl http2;
    server_name aigw.example.com;

    ssl_certificate /etc/gitlab/ssl/gitlab.example.com.crt;
    ssl_certificate_key /etc/gitlab/ssl/gitlab.example.com.key;
    ssl_protocols TLSv1.2 TLSv1.3;
    ssl_ciphers HIGH:!aNULL:!MD5;

    location / {
        grpc_pass grpc://172.17.0.1:50052;
        grpc_read_timeout 600s;
        grpc_send_timeout 600s;
    }
}
NGINX
```

The address `172.17.0.1` is the default Docker bridge gateway IP. From inside the
GitLab container, this IP reaches the host machine and the AI Gateway
container's published ports.

### Include the configuration in the GitLab NGINX

Copy the configuration file to the NGINX runtime directory inside the container:

```shell
sudo docker exec gitlab mkdir -p /var/opt/gitlab/nginx/conf
sudo docker cp /srv/gitlab/config/nginx/aigw-proxy.conf \
  gitlab:/var/opt/gitlab/nginx/conf/aigw-proxy.conf
```

> [!note]
> Do not put the file in `/etc/gitlab/nginx/`. Only files referenced by
> `custom_nginx_config` in `gitlab.rb` are loaded. The runtime directory
> is `/var/opt/gitlab/nginx/conf/`.

Add the include directive to `gitlab.rb`:

```shell
sudo docker exec -it gitlab editor /etc/gitlab/gitlab.rb
```

Find or add the `nginx['custom_nginx_config']` line:

```ruby
nginx['custom_nginx_config'] = "include /var/opt/gitlab/nginx/conf/aigw-proxy.conf;"
```

If you already have custom NGINX configurations (for example, a KeyCloak
proxy), chain them with semicolons:

```ruby
nginx['custom_nginx_config'] = "include /var/opt/gitlab/nginx/conf/keycloak-proxy.conf; include /var/opt/gitlab/nginx/conf/aigw-proxy.conf;"
```

### Reconfigure GitLab

```shell
sudo docker exec gitlab gitlab-ctl reconfigure
```

### Verify TLS

```shell
# HTTPS for AI Gateway HTTP API
curl --silent "https://aigw.example.com/monitoring/healthz"
# Expected: {}

# gRPC TLS for Agent Platform
openssl s_client -connect aigw.example.com:8443 < /dev/null 2>/dev/null | \
  grep "Verify return code"
# Expected: Verify return code: 0 (ok)
```

### Configure trust for a private CA

If you use Let's Encrypt, skip this section.

The AI Gateway, the runner, the GitLab Duo CLI in flow jobs, and developer IDEs must also trust your CA.
If one of them does not, health checks can still pass while authentication fails later.
You configure the runner and flow jobs when you register the runner in Step 7.

To configure trust for a private CA:

1. Build a CA bundle for the AI Gateway.
   Copy the bundle from the AI Gateway image, then append your CA certificate.
   The bundle must keep the public CA certificates, or calls to the AWS Bedrock endpoints fail.

   ```shell
   sudo mkdir -p /srv/enterprise-sidecar/certs
   sudo docker run --rm gitlab/model-gateway:self-hosted-v<VERSION>-ee cat /etc/ssl/certs/ca-certificates.crt | \
     sudo tee /srv/enterprise-sidecar/certs/ca-certificates.crt > /dev/null
   sudo cat /usr/local/share/ca-certificates/internal-ca.crt | sudo tee -a /srv/enterprise-sidecar/certs/ca-certificates.crt > /dev/null
   ```

   Replace `<VERSION>` with the version in your `docker-compose.yml` file.

1. In `/srv/enterprise-sidecar/docker-compose.yml`, mount the bundle in the `ai-gateway` service,
   and point `REQUESTS_CA_BUNDLE` and `SSL_CERT_FILE` to it:

   ```yaml
   services:
     ai-gateway:
       environment:
         # ...existing variables...
         REQUESTS_CA_BUNDLE: /etc/ai-gateway/certs/ca-certificates.crt
         SSL_CERT_FILE: /etc/ai-gateway/certs/ca-certificates.crt
       volumes:
         - ./certs/ca-certificates.crt:/etc/ai-gateway/certs/ca-certificates.crt:ro
   ```

1. Recreate the AI Gateway container:

   ```shell
   cd /srv/enterprise-sidecar
   sudo docker compose up -d --force-recreate ai-gateway
   ```

1. Check that the AI Gateway can fetch the GitLab signing keys over TLS.
   The `/monitoring/healthz` endpoint returns `{}` even when this connection fails, so it is not a valid check.

   ```shell
   sudo docker exec ai-gateway python3 -c \
     "import urllib.request; print(urllib.request.urlopen('https://gitlab.example.com/oauth/discovery/keys').status)"
   # Expected: 200
   ```

1. Give developers your CA certificate to install on their machines.
   IDE clients connect directly to `aigw.example.com:8443` for Agent Platform flows.
   For IDE setup, see [certificate errors in JetBrains IDEs](../../editor_extensions/jetbrains_ide/jetbrains_troubleshooting.md#certificate-errors)
   and [errors with custom certificates in VS Code](../../editor_extensions/visual_studio_code/troubleshooting.md#errors-with-custom-certificates).

The bundle does not receive CA updates from later AI Gateway images.
After you upgrade the AI Gateway image, repeat steps 1 and 3.
For FIPS-validated images and Helm chart deployments, see
[connect to a GitLab instance with a self-signed SSL certificate](../../install/install_ai_gateway.md#connect-to-a-gitlab-instance-or-model-endpoint-with-a-self-signed-ssl-certificate).

## Step 5: Connect AWS Bedrock

### Grant Bedrock access to the AI Gateway

Grant the AI Gateway only the Bedrock permissions it requires, through an IAM role that you attach to the EC2 instance.
With an instance role, you keep long-lived access keys off the disk, and you can audit the scope of the access.

To grant Bedrock access to the AI Gateway:

1. In the AWS console, go to {{< external-ui text="IAM" >}} > {{< external-ui text="Policies" >}} >
   {{< external-ui text="Create policy" >}}, and select {{< external-ui text="JSON" >}}.
1. Paste the following policy, and replace `<account-id>` with your AWS account ID:

   ```json
   {
     "Version": "2012-10-17",
     "Statement": [
       {
         "Sid": "InvokeModels",
         "Effect": "Allow",
         "Action": [
           "bedrock:InvokeModel",
           "bedrock:InvokeModelWithResponseStream"
         ],
         "Resource": [
           "arn:aws:bedrock:*::foundation-model/*",
           "arn:aws:bedrock:*:<account-id>:inference-profile/*",
           "arn:aws:bedrock:*:<account-id>:application-inference-profile/*"
         ]
       },
       {
         "Sid": "DiscoverModels",
         "Effect": "Allow",
         "Action": [
           "bedrock:ListFoundationModels",
           "bedrock:GetFoundationModel",
           "bedrock:ListInferenceProfiles",
           "bedrock:GetInferenceProfile"
         ],
         "Resource": "*"
       },
       {
         "Sid": "MarketplaceSubscribe",
         "Effect": "Allow",
         "Action": [
           "aws-marketplace:ViewSubscriptions",
           "aws-marketplace:Subscribe",
           "aws-marketplace:Unsubscribe"
         ],
         "Resource": "*"
       }
     ]
   }
   ```

   The `foundation-model` resource uses a wildcard region, because cross-region inference profiles
   (`us.` and `global.`) can invoke the model in any enabled region.
   The `application-inference-profile` resource is required only if you use an application inference profile ARN.
   The `DiscoverModels` statement is optional, because the AI Gateway does not use it.
   The statement lets you run the `aws bedrock` command in [Find your model's inference profile ID](#find-your-models-inference-profile-id) on the instance.
   The AWS Marketplace actions are required only the first time a model is used in your AWS account.

1. Name the policy, for example `gitlab-aigw-bedrock`, and create the policy.
1. Go to {{< external-ui text="IAM" >}} > {{< external-ui text="Roles" >}} > {{< external-ui text="Create role" >}}, select the AWS service {{< external-ui text="EC2" >}},
   and attach the `gitlab-aigw-bedrock` policy.
1. Attach the role to your instance.
   Go to {{< external-ui text="EC2" >}} > {{< external-ui text="Instances" >}},
   then select {{< external-ui text="Actions" >}} > {{< external-ui text="Security" >}} >
   {{< external-ui text="Modify IAM role" >}}.
1. Set the instance metadata hop limit to `2`, so the AI Gateway container can get the role credentials.
   With a hop limit of `1`, Instance Metadata Service Version 2 (IMDSv2) requests from a container might not receive a response.
   Run this command from a machine with the AWS CLI and AWS credentials that can modify the instance.
   If you don't have the AWS CLI, [install the AWS CLI](https://docs.aws.amazon.com/cli/latest/userguide/getting-started-install.html) first.

   ```shell
   aws ec2 modify-instance-metadata-options \
     --instance-id <instance-id> \
     --http-put-response-hop-limit 2 \
     --http-endpoint enabled
   ```

   Replace `<instance-id>` with the ID shown in {{< external-ui text="EC2" >}} > {{< external-ui text="Instances" >}}.

If the AI Gateway runs outside AWS and cannot use an instance role, create an IAM user with the same policy,
and create an access key for the user.
Add the key to `/srv/enterprise-sidecar/.env`:

```shell
AWS_ACCESS_KEY_ID=<access-key-id>
AWS_SECRET_ACCESS_KEY=<secret-access-key>
```

Then add the variables to the `environment` section of the `ai-gateway` service in `docker-compose.yml`:

```yaml
services:
  ai-gateway:
    environment:
      AWS_ACCESS_KEY_ID: ${AWS_ACCESS_KEY_ID}
      AWS_SECRET_ACCESS_KEY: ${AWS_SECRET_ACCESS_KEY}
```

Do not use the `AmazonBedrockFullAccess` managed policy, which also grants permissions to create and delete Bedrock resources.

### Activate Anthropic models on Bedrock

This step is required and catches most people off guard:

1. In the AWS console, go to {{< external-ui text="Amazon Bedrock" >}} > {{< external-ui text="Providers" >}} > {{< external-ui text="Anthropic" >}}.
1. Fill out the **Submit use case details** form.
1. Wait approximately 15 minutes for activation.

> [!note]
> Without this form, all Bedrock API calls to Anthropic models return:
> `"Model use case details have not been submitted for this account."`
> The old "Model access" page has been retired. Models auto-enable on
> first invocation, except Anthropic, which requires the use case form.

### Find your model's inference profile ID

Newer Claude models (Claude 4.5 Sonnet and later) require an **inference
profile ID** instead of the direct model ID.

Run this command on the EC2 instance, where the AWS CLI uses the IAM role, or on any machine with the AWS CLI.
On the instance, install the AWS CLI first.

```shell
aws bedrock list-inference-profiles --region us-east-1 --output json | \
  python3 -c "
import sys, json
profiles = json.load(sys.stdin)['inferenceProfileSummaries']
for p in profiles:
    if 'claude' in p['inferenceProfileId'].lower():
        print(p['inferenceProfileId'])
"
```

> [!note]
> Use the `us.` prefix (for example, `us.anthropic.claude-sonnet-4-6`),
> not the base model ID (`anthropic.claude-sonnet-4-6`).
>
> | Model identifier | Result |
> |---|---|
> | `bedrock/anthropic.claude-sonnet-4-6` | **400 Bad Request**: "on-demand throughput isn't supported" |
> | `bedrock/us.anthropic.claude-sonnet-4-6` | Works |
>
> The `us.` prefix routes to US-only regions. The `global.` prefix
> routes across all enabled regions.

### Use an application inference profile ARN

To track cost allocation or spend per team or project, use an
[application inference profile](https://docs.aws.amazon.com/bedrock/latest/userguide/inference-profiles-create.html)
ARN as the model identifier instead of an inference profile ID. Use the following format:

```plaintext
bedrock/converse/arn:aws:bedrock:<region>:<account-id>:application-inference-profile/<id>
```

The `converse/` prefix routes the request through the Amazon Bedrock Converse API, which is
required for ARN-based identifiers.

### Restart the AI Gateway

After you attach the IAM role or add the access key, restart the AI Gateway so it uses the new credentials:

```shell
cd /srv/enterprise-sidecar
sudo docker compose down ai-gateway
sudo docker compose up -d ai-gateway
```

## Step 6: Configure GitLab admin settings

### Set AI Gateway URLs

In the upper-right corner, select {{< ui text="Navigation|Admin" >}}.
In the left sidebar, select {{< ui text="GitLab Duo" >}}, then select {{< ui text="AiPowered|Change configuration" >}}.

| Setting | Value |
|---------|-------|
| Connection method | Indirect connections through GitLab Self-Managed |
| Local AI Gateway URL | `https://aigw.example.com` |
| Local URL for the GitLab Duo Agent Platform service | `aigw.example.com:8443` |
| AI Gateway request timeout | `300` (seconds) |

> [!note]
> The default timeout of 60 seconds is too short for Bedrock. A single
> Agent Platform flow can take 5-10 minutes. Set this to at least 300.

Select **Save changes**.

### Add a self-hosted model

In the upper-right corner, select {{< ui text="Navigation|Admin" >}}.
In the left sidebar, select {{< ui text="GitLab Duo" >}}, then select {{< ui text="AiPowered|Configure GitLab Duo Self-Hosted" >}}.

Select **Add self-hosted model** and fill in:

| Field | Value |
|-------|-------|
| Deployment name | `Bedrock Claude Sonnet 4.6` (or any descriptive name) |
| Platform | `Amazon Bedrock` |
| Model family | `Claude` |
| Model identifier | `bedrock/us.anthropic.claude-sonnet-4-6` |

> [!note]
> The model identifier must start with `bedrock/`.

Select **Test connection**. You should see:
*"Successfully connected to the self-hosted model."*

If you see "400 Bad Request", you are using the wrong model identifier.
Use the inference profile ID (`us.anthropic.claude-sonnet-4-6`), not
the direct model ID.

Select **Add model**.

### Assign the model to features

On the same page, select the **AI-native features** tab.

For each feature you want to route through Bedrock, select your
self-hosted model from the dropdown list:

| Feature | Recommended assignment |
|---------|----------------------|
| **GitLab Duo Agent Platform** > **Agents & flows** | Bedrock Claude Sonnet 4.6 |
| **GitLab Duo Agent Platform** > **Agentic Chat** | Bedrock Claude Sonnet 4.6 |
| Code Suggestions | GitLab-managed (default) or Bedrock |
| Chat | GitLab-managed (default) or Bedrock |
| Code Review | GitLab-managed (default) or Bedrock |

Assign only Agent Platform features to Bedrock first, and keep Chat and Code
Suggestions on GitLab-managed defaults. This lets you validate the
Bedrock connection without risking the everyday developer experience.
Switch more features over after you confirm everything works.

### Run the health check

After you assign the model, run the health check:

1. In the upper-right corner, select {{< ui text="Navigation|Admin" >}}.
1. In the left sidebar, select {{< ui text="GitLab Duo" >}}.
1. In the upper-right corner, select {{< ui text="CodeSuggestions|Run health check" >}}.

The {{< ui text="AI Gateway" >}}, {{< ui text="Network" >}}, {{< ui text="Code Suggestions" >}}, and {{< ui text="GitLab Duo Agent Platform" >}} checks should be green.
Other categories can also appear, depending on which features use GitLab-managed models.

The {{< ui text="Foundational flows" >}} checks fail until you register a runner in Step 7.

## Step 7: Register a runner for Agent Platform flows

Agent Platform flows create CI/CD pipelines. Without a registered runner,
flows stay in a pending state indefinitely.

### Install and register a runner

On your EC2 instance (or a separate machine), install GitLab Runner:

```shell
curl --location "https://packages.gitlab.com/install/repositories/runner/gitlab-runner/script.deb.sh" | sudo bash
sudo apt-get install -y gitlab-runner
```

To register the runner with your GitLab instance:

1. In the upper-right corner, select **Admin**.
1. In the left sidebar, select **CI/CD** > **Runners**.
1. Select **Create instance runner**.
1. In the **Tags** field, enter `gitlab--duo`.
   Flow jobs run only on runners with this tag.
1. To get a runner authentication token, select **Create runner**.
1. On the machine where you installed GitLab Runner, run:

   ```shell
   sudo gitlab-runner register \
     --url "https://gitlab.example.com" \
     --token "<RUNNER_AUTHENTICATION_TOKEN>" \
     --executor docker \
     --docker-image "ruby:3.2" \
     --description "Docker runner for Agent Platform flows"
   ```

   If you use a private CA, copy your CA certificate to the runner machine,
   and add `--tls-ca-file "<path_to_ca_certificate>"` to the command.

1. If you use a private CA, make flow jobs trust it.
   In the runner's `/etc/gitlab-runner/config.toml` file, in the `[[runners]]` section that registration created,
   add the CA to the `environment` directive and mount it in the job container:

   ```toml
   [[runners]]
     environment = [
       "GIT_SSL_CAINFO=/etc/gitlab-runner/certs/ca.crt",
       "NODE_EXTRA_CA_CERTS=/etc/gitlab-runner/certs/ca.crt"
     ]
     [runners.docker]
       volumes = ["<path_to_ca_certificate>:/etc/gitlab-runner/certs/ca.crt:ro"]
   ```

   Flow jobs ignore the runner's usual CA settings for `git clone`, and the GitLab Duo CLI in the job reads
   `NODE_EXTRA_CA_CERTS`. For more information, see
   [the certificate error in flow jobs](../../user/duo_agent_platform/troubleshooting.md#error-ssl-certificate-openssl-verify-result-unable-to-get-local-issuer-certificate-20).

For more details, see
[Install GitLab Runner](https://docs.gitlab.com/runner/install/) and
[Create and register a runner](../../tutorials/create_register_first_runner/_index.md).

For more information about runners for flows, see
[Configure runners to execute flows](../../user/duo_agent_platform/flows/execution/_index.md#configure-runners-to-execute-flows).

> [!note]
> Agent Platform flows run in Docker images. The runner must use an executor that supports
> Docker images, like `docker`.
> The `shell` executor is not supported.

## Step 8: Turn on GitLab Duo for groups and projects

Admin-level configuration (Step 6) makes GitLab Duo features available
instance-wide, but you must also turn them on for groups and projects.

### Turn on GitLab Duo for a group

1. In the top bar, select {{< ui text="Search or go to" >}} and find your group.
1. In the left sidebar, select {{< ui text="Settings" >}} > {{< ui text="General" >}}.
1. Expand {{< ui text="GitLab Duo features" >}}.
1. Under {{< ui text="AiPowered|GitLab Duo availability" >}}, select {{< ui text="AiPowered|On by default" >}}.
1. Under {{< ui text="DuoAgentPlatform|Flow execution" >}}, select the {{< ui text="DuoAgentPlatform|Allow flow execution" >}} and {{< ui text="DuoAgentPlatform|Allow foundational flows" >}} checkboxes.
1. If the group is a top-level group, select the checkbox for each foundational flow you want to turn on.
   To run the test in Step 9, select {{< ui text="FoundationalFlow|Developer" >}}.
1. Select {{< ui text="Save changes" >}}.

### Turn on GitLab Duo for a project

1. In the top bar, select {{< ui text="Search or go to" >}} and find your project.
1. In the left sidebar, select {{< ui text="Settings" >}} > {{< ui text="General" >}}.
1. Expand {{< ui text="GitLab Duo" >}}.
1. Turn on the {{< ui text="GitLab Duo" >}}, {{< ui text="DuoAgentPlatform|Allow flow execution" >}}, and {{< ui text="DuoAgentPlatform|Allow foundational flows" >}} toggles.
1. Select {{< ui text="Save changes" >}}.

For more information, see [turn GitLab Duo on or off](../../user/gitlab_duo/turn_on_off.md).

## Step 9: Verify end-to-end

### Health checks

```shell
# AI Gateway HTTP health
curl --silent "https://aigw.example.com/monitoring/healthz"
# Expected: {}

# gRPC TLS connectivity
openssl s_client -connect aigw.example.com:8443 < /dev/null 2>/dev/null | \
  grep "Verify return code"
# Expected: Verify return code: 0 (ok)
```

In the browser, run the health check:

1. In the upper-right corner, select {{< ui text="Navigation|Admin" >}}.
1. In the left sidebar, select {{< ui text="GitLab Duo" >}}.
1. In the upper-right corner, select {{< ui text="CodeSuggestions|Run health check" >}}.

All checks should be green, including {{< ui text="Foundational flows" >}}.

### Run the Rake verification task

```shell
sudo docker exec gitlab gitlab-rake "gitlab:duo:verify_self_hosted_setup[your_username]"
```

This validates the full chain: license, feature flags, AI Gateway
connectivity, and model configuration.

> [!note]
> The Rake task's model connection test uses a placeholder URL
> (`bedrockselfhostedmodel.com`) and may report a failure even when
> your deployment is working correctly. All other checks (license,
> AI Gateway, feature assignments) are valid.

### Test GitLab Duo Chat

> [!note]
> GitLab Duo Chat with Bedrock might return a 400 error
> (`"This model does not support assistant message prefill"`) on some
> AI Gateway versions. The error affects only GitLab Duo Chat. Agent Platform flows use a
> different code path and work correctly. If you see this error, keep
> Chat on GitLab-managed models and use Bedrock for Agent Platform features only.

1. Open any project in your GitLab instance.
1. On the GitLab Duo sidebar, select {{< ui text="New GitLab Duo Chat" >}} ({{< icon name="pencil-square" >}}).
1. Ask a question, like `What is a merge request?`
1. Verify you get a response.

Watch the AI Gateway logs for Bedrock activity:

```shell
sudo docker logs -f ai-gateway 2>&1 | grep -i "litellm\|bedrock\|chat"
```

### Test an Agent Platform flow

To confirm the full deployment works, run an Agent Platform flow end to end on Bedrock:

1. Create or open a project with some code.
1. Create an issue (for example, "Add input validation to the login form").
1. On the issue, start the Developer Flow.
   For example, select {{< ui text="DuoAgentPlatform|Implement" >}}.
1. Wait for the flow to finish.
   An Agent Platform flow that uses Bedrock typically takes 3-10 minutes.
1. In the left sidebar, select {{< ui text="Navigation|Build" >}} > {{< ui text="Pipelines" >}}, and look for a pipeline with `source: duo_workflow`.

Watch the AI Gateway logs during the flow:

```shell
sudo docker logs -f ai-gateway 2>&1 | grep -i "workflow\|bedrock\|litellm"
```

Expected log output during an Agent Platform flow:

```plaintext
LiteLLM completion() model= us.anthropic.claude-sonnet-4-6; provider = bedrock
```

> [!note]
> If flows complete in approximately 10 seconds, something is wrong. Healthy
> flows take minutes, not seconds. Check the AI Gateway logs for errors.

## Step 10: Monitoring (optional)

### AI Gateway Prometheus metrics

The AI Gateway exposes metrics on two ports:

| Port | Endpoint | Content |
|------|----------|---------|
| 8082 | `/metrics` | AI Gateway (FastAPI) metrics: request counts, latencies |
| 8083 | `/metrics` | DWS metrics: gRPC call counts |

To expose these for Prometheus scraping, add them to your
`docker-compose.yml` ports:

```yaml
ports:
  - "5052:5052"
  - "50052:50052"
  - "8082:8082"
  - "8083:8083"
```

And add the corresponding environment variables:

```yaml
environment:
  AIGW_FASTAPI__METRICS_HOST: "0.0.0.0"
  AIGW_FASTAPI__METRICS_PORT: "8082"
  PROMETHEUS_METRICS__ADDR: "0.0.0.0"
  PROMETHEUS_METRICS__PORT: "8083"
```

## Related topics

- [Supported models and hardware requirements](../../administration/gitlab_duo_self_hosted/supported_models_and_hardware_requirements.md)
- [Supported LLM serving platforms](../../administration/gitlab_duo_self_hosted/supported_llm_serving_platforms.md)
- [Configure GitLab to use self-hosted models](../../administration/gitlab_duo_self_hosted/configure_duo_features.md)
- [Install the AI Gateway](../../install/install_ai_gateway.md)
- [GitLab Duo Self-Hosted with Ollama](aws_googlecloud_ollama.md)
- [Install custom public certificates](https://docs.gitlab.com/omnibus/settings/ssl/#install-custom-public-certificates)

## Troubleshooting

### AI Gateway does not start

If the container exits immediately or the health check never passes:

```shell
sudo docker logs ai-gateway --tail 50
```

| Error | Fix |
|-------|-----|
| `Image not found` | You used the `latest` tag. Use an explicit version like `self-hosted-v18.9.0-ee`. |
| `AIGW_GITLAB_URL must be set` | Add the environment variable to `docker-compose.yml`. |
| Connection refused on health check | Wait 30 seconds for startup. If persistent, check port bindings. |

### Health check fails in Admin UI

| Check | Common cause | Fix |
|-------|-------------|-----|
| AI Gateway: Not connected | Wrong URL in admin settings | Use `https://aigw.example.com` (not `http://`, not port 5052). |
| Network: Unreachable | DNS not resolving inside container | Verify with `docker exec gitlab dig aigw.example.com`. |
| GitLab Duo Agent Platform: Unavailable | Port 8443 not published | Recreate the GitLab container with `--publish 8443:8443`. |

### 400 Bad Request when testing model connection

You are using a direct model ID instead of an inference profile ID.

Change `bedrock/anthropic.claude-sonnet-4-6` to
`bedrock/us.anthropic.claude-sonnet-4-6` (note the `us.` prefix).

### Error: `Model use case details have not been submitted`

You might get an error that states:

```plaintext
Model use case details have not been submitted for this account.
```

This issue occurs when the Anthropic use case form has not been submitted for your AWS account.

To resolve this issue:

1. In the AWS console, go to {{< external-ui text="Amazon Bedrock" >}} > {{< external-ui text="Providers" >}} > {{< external-ui text="Anthropic" >}}.
1. Submit the use case details form.
1. Wait approximately 15 minutes for activation.
1. Retry.

### TLS errors

If `curl "https://aigw.example.com/monitoring/healthz"` returns an SSL error:

1. Verify you added `aigw.example.com` to `letsencrypt['alt_names']` in `gitlab.rb`.
1. Verify you ran `gitlab-ctl renew-le-certs`.
1. Verify the NGINX configuration uses the correct certificate path.
1. Verify the NGINX configuration file is at `/var/opt/gitlab/nginx/conf/` (not `/etc/gitlab/nginx/`).
1. Verify `custom_nginx_config` in `gitlab.rb` references the file.

If you use a private CA, steps 1 and 2 do not apply.
Instead, verify that your certificate lists both hostnames as SANs,
and that your CA certificate is in `/srv/gitlab/config/trusted-certs/`.

### Error: `401 Unauthorized` from the AI Gateway

GitLab Duo requests fail with `401 Unauthorized`, but the AI Gateway health check passes.
The AI Gateway logs show an empty token issuer:

```plaintext
token_issuer: ""
```

This issue occurs when the AI Gateway cannot fetch the GitLab JSON Web Key Set (JWKS),
usually because it does not trust the certificate that GitLab serves.
The `/monitoring/healthz` endpoint does not test this connection,
so the failure appears only when a request requires authentication.

The GitLab Duo Workflow Service in the same container fetches the keys when it starts.
If the fetch fails, the logs show `Could not prefetch keys`, the service stops,
and Agent Platform flows fail.
The container and the health check stay up.

To resolve this issue:

1. Check that the AI Gateway can reach `https://gitlab.example.com/oauth/discovery/keys`.
   See [Configure trust for a private CA](#configure-trust-for-a-private-ca).
1. If you get a certificate error, rebuild the CA bundle and mount it in the AI Gateway container.
   The bundle must contain the public CA certificates and your CA certificate.
1. Recreate the AI Gateway container.
   The AI Gateway caches a failed fetch for up to 24 hours, so you must recreate the container to fetch the keys again.

### Agent Platform flows do not start

If you start a flow but no pipeline appears:

1. Verify a runner is registered and online.
   In the upper-right corner, select {{< ui text="Navigation|Admin" >}}.
   In the left sidebar, select {{< ui text="Admin|CI/CD" >}} > {{< ui text="Runners" >}}.
   See [Step 7](#step-7-register-a-runner-for-agent-platform-flows).
1. Verify GitLab Duo is turned on for the group and project.
   See [Step 8](#step-8-turn-on-gitlab-duo-for-groups-and-projects).
1. Verify the user has GitLab Credits or a GitLab Duo seat.
   In the upper-right corner, select {{< ui text="Navigation|Admin" >}}.
   In the left sidebar, select {{< ui text="GitLab Duo" >}}, then by {{< ui text="UsageQuota|Seat utilization" >}}, select {{< ui text="AiPowered|Assign seats" >}}.
1. Verify port 8443 is published on the GitLab container.

### NGINX configuration not taking effect

After editing `gitlab.rb` and running reconfigure:

1. Verify the file exists in the runtime directory:

   ```shell
   sudo docker exec gitlab ls -la /var/opt/gitlab/nginx/conf/
   ```

1. If missing, copy it again:

   ```shell
   sudo docker cp /srv/gitlab/config/nginx/aigw-proxy.conf \
     gitlab:/var/opt/gitlab/nginx/conf/aigw-proxy.conf
   ```

1. Reconfigure and restart NGINX:

   ```shell
   sudo docker exec gitlab gitlab-ctl reconfigure
   sudo docker exec gitlab gitlab-ctl restart nginx
   ```
