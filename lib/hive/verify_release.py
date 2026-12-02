"""Verify GitHub SLSA provenance with Sigstore's public trust root."""
import hashlib
import json
import re
import sys
from pathlib import Path

REPOSITORY = "https://github.com/realrandolph/hive"
WORKFLOW = REPOSITORY + "/.github/workflows/check.yml@refs/heads/main"
ISSUER = "https://token.actions.githubusercontent.com"


def verify_statement(payload_type, payload, artifact):
    if payload_type != "application/vnd.in-toto+json":
        raise ValueError("Unexpected DSSE payload type")
    statement = json.loads(payload)
    if (statement.get("_type") != "https://in-toto.io/Statement/v1"
            or statement.get("predicateType") != "https://slsa.dev/provenance/v1"):
        raise ValueError("Unexpected attestation statement")
    digest = hashlib.sha256(artifact.read_bytes()).hexdigest()
    if not any(s.get("name") == artifact.name and s.get("digest", {}).get("sha256") == digest
               for s in statement.get("subject", [])):
        raise ValueError("Attestation does not cover this installer")


def verify(artifact, bundle, commit):
    from sigstore.models import Bundle
    from sigstore.verify import Verifier, policy

    if not re.fullmatch(r"[0-9a-f]{40}", commit):
        raise ValueError("Invalid release commit")
    rules = policy.AllOf([
        policy.Identity(identity=WORKFLOW, issuer=ISSUER),
        policy.OIDCSourceRepositoryURI(REPOSITORY),
        policy.OIDCSourceRepositoryIdentifier("1480468246"),
        policy.OIDCSourceRepositoryDigest(commit),
        policy.OIDCSourceRepositoryRef("refs/heads/main"),
        policy.OIDCBuildTrigger("push"),
        policy.OIDCRunnerEnvironment("github-hosted"),
    ])
    payload_type, payload = Verifier.production().verify_dsse(
        Bundle.from_json(bundle.read_bytes()), rules)
    verify_statement(payload_type, payload, artifact)


if __name__ == "__main__":
    try:
        verify(Path(sys.argv[1]), Path(sys.argv[2]), sys.argv[3])
    except Exception as exc:
        print(f"Attestation verification failed: {exc}", file=sys.stderr)
        sys.exit(1)
