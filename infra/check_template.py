#!/usr/bin/env python3
"""INF1 (infrastructure as code): security checks cfn-lint doesn't make.

cfn-lint checks that the template is valid CloudFormation. This checks that it
still says what INF1 promised: least-privilege IAM, no SSH, HTTPS from
CloudFront only, encrypted storage, write-only backups, no secret in outputs.
Runs in CI after cfn-lint (it uses cfn-lint's YAML reader). No AWS calls.

Usage: python infra/check_template.py [infra/bb-prod.yaml]
"""
import json
import sys

from cfnlint.decode import decode

DEFAULT_PATH = "infra/bb-prod.yaml"
DEPLOY_SUB = "repo:${GitHubRepository}:environment:production"
GITHUB = "token.actions.githubusercontent.com"
# Actions that may use Resource "*" because AWS offers no resource-level control.
STAR_OK = {"ecr:GetAuthorizationToken", "ssm:GetCommandInvocation"}


def as_list(value):
    return value if isinstance(value, list) else [value]


def statements(policy_document):
    return as_list(policy_document["Statement"])


def role_statements(resources, role_name):
    """Every statement attached to a role: inline policies plus RolePolicy resources."""
    role = resources[role_name]["Properties"]
    found = [s for p in role.get("Policies", []) for s in statements(p["PolicyDocument"])]
    for res in resources.values():
        if res["Type"] == "AWS::IAM::RolePolicy" and res["Properties"]["RoleName"] == {"Ref": role_name}:
            found += statements(res["Properties"]["PolicyDocument"])
    return found


def allowed_actions(stmts):
    return {a for s in stmts if s["Effect"] == "Allow" for a in as_list(s["Action"])}


def check(template):
    errors = []
    res = template["Resources"]

    def expect(condition, message):
        if not condition:
            errors.append(message)

    # --- every Allow: no wildcard actions; Resource "*" only where AWS forces it
    for name, r in res.items():
        docs = []
        if r["Type"] == "AWS::IAM::Role":
            docs = [p["PolicyDocument"] for p in r["Properties"].get("Policies", [])]
        elif r["Type"] in ("AWS::IAM::RolePolicy", "AWS::S3::BucketPolicy"):
            docs = [r["Properties"]["PolicyDocument"]]
        for doc in docs:
            for s in statements(doc):
                if s["Effect"] != "Allow":
                    continue
                actions = as_list(s["Action"])
                expect(not any("*" in a for a in actions), f"{name}: wildcard action in {actions}")
                if "*" in as_list(s.get("Resource", [])):
                    expect(set(actions) <= STAR_OK, f"{name}: Resource * for {actions}")

    # --- deploy role: trusted only by this repo's production environment
    trust = statements(res["DeployRole"]["Properties"]["AssumeRolePolicyDocument"])
    expect(len(trust) == 1, "DeployRole: exactly one trust statement")
    cond = trust[0].get("Condition", {})
    expect(set(cond) == {"StringEquals"}, "DeployRole: trust uses StringEquals only (no StringLike wildcards)")
    eq = cond.get("StringEquals", {})
    expect(eq.get(f"{GITHUB}:aud") == "sts.amazonaws.com", "DeployRole: audience must be sts.amazonaws.com")
    expect(eq.get(f"{GITHUB}:sub") == {"Fn::Sub": DEPLOY_SUB}, "DeployRole: subject must be the production environment")
    expect(
        allowed_actions(role_statements(res, "DeployRole"))
        == {
            "ecr:GetAuthorizationToken", "ecr:BatchCheckLayerAvailability", "ecr:BatchGetImage",
            "ecr:InitiateLayerUpload", "ecr:UploadLayerPart", "ecr:CompleteLayerUpload", "ecr:PutImage",
            "ssm:SendCommand", "ssm:GetCommandInvocation",
        },
        "DeployRole: actions differ from INF1's list",
    )
    send = [s for s in role_statements(res, "DeployRole") if "ssm:SendCommand" in as_list(s["Action"])]
    send_resources = json.dumps([as_list(s["Resource"]) for s in send])
    expect("document/${DeployDocument}" in send_resources and "instance/${Server}" in send_resources
           and "AWS-RunShellScript" not in send_resources and len(json.loads(send_resources)[0]) == 2,
           "DeployRole: SendCommand limited to the bb-deploy document on the one server")

    # --- bb-deploy document: one parameter, a full commit SHA, nothing else
    content = res["DeployDocument"]["Properties"]["Content"]
    expect(set(content["parameters"]) == {"sha"}
           and content["parameters"]["sha"].get("allowedPattern") == "^[0-9a-f]{40}$",
           "DeployDocument: sha must be exactly 40 hex characters")
    steps = content["mainSteps"]
    commands = steps[0]["inputs"]["runCommand"] if len(steps) == 1 else []
    script = commands[0].get("Fn::Sub", "") if len(commands) == 1 and isinstance(commands[0], dict) else ""
    lines = [line.strip() for line in script.splitlines() if line.strip()]
    # D-054: the SHA is used once, quoted, and only the copied deploy.sh runs.
    expect(script.count("{{") == 1 and "SHA='{{ sha }}'" in lines,
           "DeployDocument: the sha parameter is used once, as SHA='{{ sha }}'")
    expect(lines[:1] == ["set -euo pipefail"] and lines[-1:] == ['exec "$REL/deploy.sh" "$SHA"'],
           "DeployDocument: stops on any error and ends by running the release's deploy.sh")
    expect('docker cp "$CID:/rails/deploy/deploy.sh" "$REL/"' in lines,
           "DeployDocument: deploy.sh comes out of bb-app:<sha>")
    expect(not any(word in script for word in ("curl ", "wget ", "--with-decryption", "set -x")),
           "DeployDocument: no downloads, no secret reads, no tracing in the bootstrap")

    # --- instance role: pull, read /bb/prod, write-only backups; never read/delete/decrypt
    inst = allowed_actions(role_statements(res, "InstanceRole"))
    for banned in ("s3:GetObject", "s3:DeleteObject", "s3:ListBucket", "kms:Decrypt", "ssm:PutParameter"):
        expect(banned not in inst, f"InstanceRole: must not allow {banned}")
    expect(
        inst == {
            "ecr:GetAuthorizationToken", "ecr:BatchCheckLayerAvailability", "ecr:BatchGetImage",
            "ecr:GetDownloadUrlForLayer", "ssm:GetParametersByPath", "ssm:GetParameters",
            "ssm:GetParameter", "s3:PutObject", "kms:GenerateDataKey",
        },
        "InstanceRole: actions differ from INF1's list",
    )
    puts = json.dumps([s["Resource"] for s in role_statements(res, "InstanceRole")
                       if "s3:PutObject" in as_list(s["Action"])])
    expect("/daily/*" in puts and "/predeploy/*" in puts and "/exports/*" in puts
           and '/*"' not in puts.replace("/daily/*", "").replace("/predeploy/*", "").replace("/exports/*", ""),
           "InstanceRole: PutObject only under daily/, predeploy/ and exports/ (PRIV1)")

    # --- KMS key policy: instance GenerateDataKey only; Decrypt only for the owner
    for s in statements(res["BackupKey"]["Properties"]["KeyPolicy"]):
        actions = set(as_list(s["Action"]))
        principal = json.dumps(s["Principal"])
        if "InstanceRole" in principal:
            expect(actions == {"kms:GenerateDataKey"}, "BackupKey: instance role gets GenerateDataKey only")
        if "kms:Decrypt" in actions or any(a in actions for a in ("kms:*", "kms:Encrypt", "kms:GenerateDataKey*")):
            expect("OwnerPrincipalArn" in principal and "kms:*" not in actions,
                   "BackupKey: only the owner may decrypt; no kms:*")

    # --- network: inbound 443 from the CloudFront prefix list only, nothing else
    ingress = res["ServerSecurityGroup"]["Properties"].get("SecurityGroupIngress", [])
    expect(
        len(ingress) == 1 and ingress[0].get("FromPort") == 443 and ingress[0].get("ToPort") == 443
        and ingress[0].get("SourcePrefixListId") == {"Ref": "CloudFrontPrefixListId"}
        and "CidrIp" not in ingress[0] and "CidrIpv6" not in ingress[0],
        "ServerSecurityGroup: only 443 from the CloudFront prefix list",
    )
    expect(not any(r["Type"] == "AWS::EC2::SecurityGroupIngress" for r in res.values()),
           "No separate ingress rules")

    # --- server: no SSH key, IMDSv2 hop 1, encrypted gp3
    server = res["Server"]["Properties"]
    expect("KeyName" not in server, "Server: no key pair")
    meta = server["MetadataOptions"]
    expect(meta.get("HttpTokens") == "required" and meta.get("HttpPutResponseHopLimit") == 1,
           "Server: IMDSv2 required, hop limit 1")
    ebs = server["BlockDeviceMappings"][0]["Ebs"]
    expect(ebs.get("Encrypted") is True and ebs.get("VolumeType") == "gp3", "Server: encrypted gp3 root volume")

    # --- bucket: public access blocked, versioned, SSE-KMS with our key, TLS only
    bucket = res["BackupBucket"]["Properties"]
    expect(all(bucket["PublicAccessBlockConfiguration"].values()) and len(bucket["PublicAccessBlockConfiguration"]) == 4,
           "BackupBucket: all four Block Public Access settings on")
    expect(bucket["VersioningConfiguration"]["Status"] == "Enabled", "BackupBucket: versioning on")
    sse = bucket["BucketEncryption"]["ServerSideEncryptionConfiguration"][0]
    expect(sse["ServerSideEncryptionByDefault"]["SSEAlgorithm"] == "aws:kms"
           and sse["ServerSideEncryptionByDefault"].get("KMSMasterKeyID") == {"Fn::GetAtt": ["BackupKey", "Arn"]}
           and sse.get("BucketKeyEnabled") is True,
           "BackupBucket: SSE-KMS with BackupKey and a Bucket Key")
    rules = {r["Id"]: r for r in bucket["LifecycleConfiguration"]["Rules"]}
    exports = rules.get("expire-exports", {})
    expect(exports.get("Status") == "Enabled" and exports.get("Prefix") == "exports/" and exports.get("ExpirationInDays") == 1
           and exports.get("NoncurrentVersionExpiration") == {"NoncurrentDays": 1},
           "BackupBucket: exports/ expire after 1 day, old versions too (PRIV1)")
    tls = [s for s in statements(res["BackupBucketPolicy"]["Properties"]["PolicyDocument"]) if s["Effect"] == "Deny"]
    expect(any(s.get("Condition", {}).get("Bool", {}).get("aws:SecureTransport") == "false" for s in tls),
           "BackupBucketPolicy: deny non-TLS requests")

    # --- ECR: immutable tags, scan on push, keep 5
    for repo in ("AppRepository", "CaddyRepository"):
        p = res[repo]["Properties"]
        rule = json.loads(p["LifecyclePolicy"]["LifecyclePolicyText"])["rules"][0]["selection"]
        expect(p.get("ImageTagMutability") == "IMMUTABLE" and p["ImageScanningConfiguration"]["ScanOnPush"] is True
               and rule["countNumber"] == 5, f"{repo}: immutable, scan on push, keep 5")

    # --- CloudFront: HTTPS both legs, no caching, Host not forwarded, secret header
    dist = res["Distribution"]["Properties"]["DistributionConfig"]
    origin = dist["Origins"][0]
    behaviour = dist["DefaultCacheBehavior"]
    expect(origin["CustomOriginConfig"]["OriginProtocolPolicy"] == "https-only"
           and origin["CustomOriginConfig"]["OriginSSLProtocols"] == ["TLSv1.2"], "Distribution: origin HTTPS, TLS 1.2")
    expect(behaviour["ViewerProtocolPolicy"] == "https-only", "Distribution: viewers HTTPS only")
    expect(behaviour["CachePolicyId"] == "4135ea2d-6df8-44a3-9df3-4b5a84be39ad", "Distribution: CachingDisabled")
    expect(behaviour["OriginRequestPolicyId"] == "b689b0a8-53d0-40ab-baf2-68738e2966ac",
           "Distribution: AllViewerExceptHostHeader (Host must not reach Caddy)")
    expect(origin.get("OriginCustomHeaders") == [{"HeaderName": "X-Origin-Verify",
                                                   "HeaderValue": {"Ref": "OriginVerifySecret"}}],
           "Distribution: X-Origin-Verify from the NoEcho parameter")
    expect("Logging" not in dist, "Distribution: no access logs")

    # --- secrets: NoEcho, and never in outputs
    expect(template["Parameters"]["OriginVerifySecret"].get("NoEcho") is True, "OriginVerifySecret must be NoEcho")
    expect("OriginVerifySecret" not in json.dumps(template.get("Outputs", {})), "No secret in Outputs")
    expect(not any(r["Type"] in ("AWS::SSM::Parameter", "AWS::IAM::AccessKey", "AWS::IAM::User")
                   for r in res.values()), "No SSM parameters, IAM users or access keys in the template")

    return errors


def main():
    path = sys.argv[1] if len(sys.argv) > 1 else DEFAULT_PATH
    template, matches = decode(path)
    if matches:
        for m in matches:
            print(m)
        return 1
    errors = check(template)
    for e in errors:
        print(f"FAIL {e}")
    print("All INF1 template checks passed" if not errors else f"{len(errors)} check(s) failed")
    return 1 if errors else 0


if __name__ == "__main__":
    sys.exit(main())
