from __future__ import annotations

from fastapi import APIRouter, Request
from pydantic import BaseModel, Field

from ..services import identity

router = APIRouter(prefix="/api/v1/activation", tags=["Device activation"])


class ChallengeRequest(BaseModel):
    device_id: str = Field(pattern=f"^{identity.MAC}$")


class BindChallengeRequest(ChallengeRequest):
    client_id: str = Field(pattern=f"^{identity.CLIENT}$")


class ProofRequest(BaseModel):
    challenge_id: str = Field(pattern=r"^[0-9a-f]{32}$")
    proof: str = Field(pattern=r"^[0-9a-f]{64}$")


def limit(request: Request):
    # Trust the socket peer; never accept client-supplied X-Forwarded-For here.
    identity.limited(request.client.host if request.client else "unknown")


@router.post("/device/challenge")
def device_challenge(req: ChallengeRequest, request: Request):
    limit(request)
    return identity.challenge(req.device_id, "activate")


@router.post("/device/complete")
def device_complete(req: ProofRequest, request: Request):
    limit(request)
    return identity.complete(req.challenge_id, req.proof, "activate")


@router.post("/app/challenge")
def app_challenge(req: BindChallengeRequest, request: Request):
    limit(request)
    return identity.challenge(req.device_id, "bind", req.client_id)


@router.post("/app/complete")
def app_complete(req: ProofRequest, request: Request):
    limit(request)
    return identity.complete(req.challenge_id, req.proof, "bind")
