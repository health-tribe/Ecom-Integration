"""Phase 3A Resolution, Maker-Checker & Financial Command domain services."""
from customer_support.domain.resolution.gateway import CommandGateway
from customer_support.domain.resolution.service import ResolutionService

__all__ = ["CommandGateway", "ResolutionService"]
