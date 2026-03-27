# Logicworks AWS Multi-Region Infrastructure — Step-by-Step Guide

## What Are We Building?
```
Your Code (GitHub)
    ↓
AWS CodePipeline picks it up automatically
    ↓
CodeBuild builds a Docker image → pushes to ECR (image storage)
    ↓                                    ↓
ECR replicates image              to second region automatically
    ↓                                    ↓
Deploy to Staging (us-east-1)
    ↓
YOU get an email → "Approve or Reject?"
    ↓ (you click Approve)
Deploy to Production (us-east-1 AND us-west-2)
    ↓
CloudWatch watches everything → emails you if something breaks
```

---

## Prerequisites — What You Need Before Starting

- An **AWS Free Tier account** → [Sign up here](https://aws.amazon.com/free/)
- A **GitHub account** → [Sign up here](https://github.com)
- **Terraform** installed on your computer → [Install guide](https://developer.hashicorp.com/terraform/install)
- **AWS CLI** installed and configured → [Install guide](https://docs.aws.amazon.com/cli/latest/userguide/getting-started-install.html)

---

## STEP 1: Configure AWS CLI on Your Computer

Open your terminal and run:
```bash
aws configure
```
It will ask you 4 things:
```
AWS Access Key ID:     <paste your access key>
AWS Secret Access Key: <paste your secret key>
Default region name:   us-east-1
Default output format: json
```

**Don't have access keys?** Here's how to get them:
1. Go to [AWS Console](https://console.aws.amazon.com) → log in
2. Click your **account name** (top-right corner) → **Security credentials**
3. Scroll down to **Access keys** → **Create access key**
4. Copy both the Access Key ID and Secret Access Key (save them somewhere safe, you'll only see the secret once)

---

## STEP 2: Create a GitHub Repository

1. Go to [github.com/new](https://github.com/new)
2. Repository name: `logicworks-app` (or whatever you want)
3. Make it **Public** (easier for free tier)
4. Click **Create repository**
5. Now push the app files to this repo:

```bash
cd app/
git init
git add Dockerfile index.html buildspec.yml
git commit -m "initial app"
git branch -M main
git remote add origin https://github.com/YOUR_USERNAME/logicworks-app.git
git push -u origin main
```

Replace `YOUR_USERNAME` with your actual GitHub username.

---

## STEP 3: Create a GitHub Personal Access Token

CodePipeline needs permission to read your GitHub repo.

1. Go to [github.com/settings/tokens](https://github.com/settings/tokens?type=beta)
2. Click **Generate new token** → **Fine-grained token**
3. Fill in:
   - Token name: `logicworks-aws`
   - Expiration: 90 days (or whatever you want)
   - Repository access: **Only select repositories** → pick your `logicworks-app` repo
   - Permissions → **Repository permissions**:
     - Contents: **Read-only**
     - Metadata: **Read-only**
4. Click **Generate token**
5. **COPY THE TOKEN NOW** — you won't see it again!

---

## STEP 4: Fill In Your Terraform Variables

Back in this project folder, run:
```bash
cp terraform.tfvars.example terraform.tfvars
```

Open `terraform.tfvars` in any text editor and fill it in:
```hcl
project_name       = "logicworks"
primary_region     = "us-east-1"
secondary_region   = "us-west-2"
github_owner       = "your-github-username"      # ← change this
github_repo        = "logicworks-app"             # ← your repo name from Step 2
github_branch      = "main"
github_token       = "github_pat_xxxxxxxxxxxx"    # ← paste token from Step 3
notification_email = "your-email@example.com"     # ← your real email
container_port     = 80
```

**Save the file.**

---

## STEP 5: Deploy Everything with Terraform

Run these commands one by one:
echo 'export PATH="$HOME/bin:$PATH"' >> ~/.bashrc
source ~/.bashrc

```bash
# 1. Initialize Terraform (downloads AWS provider)
terraform init

# 2. Preview what will be created (nothing is created yet, just a preview)
terraform plan

# 3. Actually create everything (type "yes" when it asks)
terraform apply
```

This will take **5-10 minutes**. It's creating:
- 2 VPCs (one per region) with subnets, NAT gateways, internet gateways
- VPC peering between the two regions
- ECR repositories (Docker image storage) with cross-region replication
- 2 ECS Fargate clusters with load balancers
- The full CI/CD pipeline
- CloudWatch alarms and dashboards
- SNS topics for notifications

When it finishes, you'll see outputs like:
```
primary_alb_dns    = "logicworks-alb-us-east-1-123456.us-east-1.elb.amazonaws.com"
secondary_alb_dns  = "logicworks-alb-us-west-2-789012.us-west-2.elb.amazonaws.com"
pipeline_name      = "logicworks-pipeline"
```

---

## STEP 6: Complete the GitHub Connection (AWS Console)

Terraform created the connection, but AWS needs YOU to authorize it with GitHub. This is a one-time thing.

1. Go to [AWS Console](https://console.aws.amazon.com) → make sure you're in **us-east-1** (top-right dropdown)
2. Search for **CodePipeline** in the search bar → click it
3. In the left sidebar, click **Settings** → **Connections**
4. You'll see a connection called `logicworks-github` with status **Pending**
5. Click on it → click **Update pending connection**
6. A GitHub popup appears → click **Authorize AWS Connector for GitHub**
7. Select your GitHub account → **Install a new app** (or select existing)
8. Pick the repository you created → click **Install**
9. Back in AWS → click **Connect**
10. Status should now say **Available** ✅

---

## STEP 7: Confirm Your Email Subscriptions (AWS Console)

You'll receive **3 emails** from AWS SNS (check spam folder too):

1. **Pipeline Approval notifications** — for when the pipeline needs your approval
2. **Monitoring alerts us-east-1** — for when something breaks in primary region
3. **Monitoring alerts us-west-2** — for when something breaks in secondary region

**Open each email and click "Confirm subscription"** — if you don't, you won't get notifications.

---

## STEP 8: Trigger the Pipeline

The pipeline should trigger automatically when you push code. If it doesn't (because the connection was pending), trigger it manually:

1. Go to [AWS Console](https://console.aws.amazon.com) → search **CodePipeline**
2. Click on `logicworks-pipeline`
3. Click **Release change** (top-right orange button)
4. Watch it go through the stages:
   - ✅ **Source** — pulls code from GitHub
   - ✅ **Build** — builds Docker image, pushes to ECR
   - ✅ **Staging** — deploys to ECS in us-east-1
   - ⏸️ **Approval** — WAITING FOR YOU
   - ⬜ **Production** — not started yet

---

## STEP 9: Approve the Deployment (AWS Console)

1. You'll get an email saying "Approval needed"
2. Go to **CodePipeline** → click on `logicworks-pipeline`
3. At the **Approval** stage, click **Review**
4. Add a comment like "Looks good" → click **Approve**
5. The pipeline continues to **Production** → deploys to BOTH regions

---

## STEP 10: Verify Everything is Working

### Check your app is running:
Open these URLs in your browser (from the `terraform apply` output):
- Primary: `http://<primary_alb_dns>` → should show "Logicworks - Running on AWS ECS"
- Secondary: `http://<secondary_alb_dns>` → same page, different region

### Check monitoring dashboards:
1. Go to [AWS Console](https://console.aws.amazon.com) → search **CloudWatch**
2. Left sidebar → **Dashboards**
3. Click `logicworks-us-east-1` or `logicworks-us-west-2`
4. You'll see CPU, memory, request counts, and error graphs

### Check ECR replication:
1. Go to AWS Console → search **ECR**
2. Switch between regions (top-right) — you should see `logicworks-app` repo in BOTH us-east-1 and us-west-2
3. Both should have the same Docker image

---

## How to Deploy New Code (Day-to-Day)

After initial setup, deploying new code is simple:

```bash
# Edit your app (e.g., change index.html)
cd app/
echo '<html><body><h1>Version 2!</h1></body></html>' > index.html

# Push to GitHub
git add .
git commit -m "updated to v2"
git push
```

That's it! The pipeline will:
1. Detect the push automatically
2. Build a new Docker image
3. Deploy to staging
4. Email you for approval
5. After you approve → deploy to both regions

---

## Cleanup — Delete Everything (So You Don't Get Charged)

When you're done, destroy all resources:
```bash
terraform destroy
```
Type `yes` when asked. This removes everything from AWS.

---

## Cost Breakdown (Free Tier)

| Service | Free Tier | What We Use |
|---|---|---|
| ECR | 500 MB storage | ✅ Free (tiny images) |
| CodeBuild | 100 build-min/month | ✅ Free (small builds) |
| CodePipeline | 1 free pipeline | ✅ Free (we use 1) |
| ECS Fargate | None (not free tier) | ⚠️ ~$0.01/hr per task |
| ALB | 750 hrs/month (12 months) | ✅ Free first year |
| NAT Gateway | Not free | ⚠️ ~$0.045/hr per region |
| CloudWatch | Basic free | ✅ Free |
| VPC Peering | Data transfer charges | ✅ Minimal |
| S3 | 5 GB free | ✅ Free |
| SNS | 1M free publishes | ✅ Free |

**Biggest costs**: NAT Gateways (~$2.16/day for 2 regions). Run `terraform destroy` when not testing.

---

## Troubleshooting

| Problem | Fix |
|---|---|
| Pipeline stuck at Source | Complete the GitHub connection (Step 6) |
| No approval email | Confirm SNS subscription (Step 7), check spam |
| ECS service won't start | Check CloudWatch Logs: `/ecs/logicworks-us-east-1` |
| Build fails | Go to CodeBuild → click the build → read the logs |
| "Connection pending" error | You skipped Step 6 — go complete the GitHub connection |
| Can't access ALB URL | Wait 2-3 minutes for ECS tasks to become healthy |
