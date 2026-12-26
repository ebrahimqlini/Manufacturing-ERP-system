from fastapi import APIRouter

from app.routers import (
    admin_auth,
    admin_devices,
    admin_factories,
    admin_subscriptions,
    admin_updates,
    devices,
    health,
    public_key,
    updates,
)

api_router = APIRouter()
api_router.include_router(health.router)
api_router.include_router(public_key.router)
api_router.include_router(devices.router)
api_router.include_router(admin_auth.router)
api_router.include_router(admin_factories.router)
api_router.include_router(admin_subscriptions.router)
api_router.include_router(admin_devices.router)
api_router.include_router(admin_updates.router)
api_router.include_router(updates.router)
