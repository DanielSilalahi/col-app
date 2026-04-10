import os
import uuid
from datetime import datetime
from fastapi import APIRouter, Depends, UploadFile, File, Form, HTTPException
from sqlalchemy.orm import Session
from core.database import get_db
from core.config import settings
from core.dependencies import get_current_user_api
from models.user import User
from models.customer import Customer
from models.collection import Collection
from models.activity_log import ActivityLog
from schemas.collection import CollectionCreateRequest, CollectionSyncRequest, CollectionResponse
from typing import Optional

router = APIRouter(prefix="/api/collections", tags=["Collection API"])


@router.post("", response_model=CollectionResponse)
def create_collection(
    payload: CollectionCreateRequest,
    user: User = Depends(get_current_user_api),
    db: Session = Depends(get_db),
):
    """Submit a collection update (status change)."""
    customer = db.query(Customer).filter(
        Customer.id == payload.customer_id,
        Customer.assigned_agent_id == user.id,
    ).first()
    if not customer:
        raise HTTPException(status_code=404, detail="Customer tidak ditemukan")

    # Validate status
    valid_statuses = ["bayar", "janji_bayar", "tidak_ketemu"]
    if payload.status not in valid_statuses:
        raise HTTPException(status_code=400, detail=f"Status harus salah satu: {', '.join(valid_statuses)}")

    collection = Collection(
        customer_id=payload.customer_id,
        agent_id=user.id,
        status=payload.status,
        notes=payload.notes,
        gps_lat=payload.gps_lat,
        gps_lng=payload.gps_lng,
        timestamp=payload.timestamp,
    )
    db.add(collection)

    # Update customer status
    customer.status = payload.status
    if payload.notes:
        customer.notes = payload.notes

    # Log activity
    log = ActivityLog(
        user_id=user.id,
        action="collection_update",
        detail=f"Customer #{customer.id} ({customer.name}): {payload.status}",
    )
    db.add(log)
    db.commit()
    db.refresh(collection)

    return CollectionResponse.model_validate(collection)


@router.post("/upload-photo", response_model=CollectionResponse)
async def upload_photo(
    collection_id: int = Form(...),
    gps_lat: Optional[float] = Form(None),
    gps_lng: Optional[float] = Form(None),
    file: UploadFile = File(...),
    user: User = Depends(get_current_user_api),
    db: Session = Depends(get_db),
):
    """Upload photo evidence for a collection."""
    collection = db.query(Collection).filter(
        Collection.id == collection_id,
        Collection.agent_id == user.id,
    ).first()
    if not collection:
        raise HTTPException(status_code=404, detail="Collection record tidak ditemukan")

    # Save file
    ext = os.path.splitext(file.filename or "photo.jpg")[1] or ".jpg"
    filename = f"{uuid.uuid4().hex}{ext}"
    filepath = os.path.join(settings.UPLOAD_DIR, filename)

    contents = await file.read()
    with open(filepath, "wb") as f:
        f.write(contents)

    collection.photo_url = f"/uploads/{filename}"
    if gps_lat is not None:
        collection.gps_lat = gps_lat
    if gps_lng is not None:
        collection.gps_lng = gps_lng

    # Log activity
    log = ActivityLog(
        user_id=user.id,
        action="upload_foto",
        detail=f"Collection #{collection_id}, file: {filename}",
    )
    db.add(log)
    db.commit()
    db.refresh(collection)

    return CollectionResponse.model_validate(collection)


@router.post("/sync")
def sync_collections(
    payload: CollectionSyncRequest,
    user: User = Depends(get_current_user_api),
    db: Session = Depends(get_db),
):
    """Batch sync collections from offline queue."""
    synced = []
    errors = []
    now = datetime.utcnow()

    for item in payload.items:
        try:
            customer = db.query(Customer).filter(
                Customer.id == item.customer_id,
                Customer.assigned_agent_id == user.id,
            ).first()
            if not customer:
                errors.append({"customer_id": item.customer_id, "error": "Customer tidak ditemukan"})
                continue

            collection = Collection(
                customer_id=item.customer_id,
                agent_id=user.id,
                status=item.status,
                notes=item.notes,
                gps_lat=item.gps_lat,
                gps_lng=item.gps_lng,
                timestamp=item.timestamp,
                synced_at=now,
            )
            db.add(collection)

            # Update customer status to latest
            customer.status = item.status

            synced.append(item.customer_id)
        except Exception as e:
            errors.append({"customer_id": item.customer_id, "error": str(e)})

    if synced:
        log = ActivityLog(
            user_id=user.id,
            action="batch_sync",
            detail=f"Synced {len(synced)} collections",
        )
        db.add(log)
        db.commit()

    return {
        "synced_count": len(synced),
        "error_count": len(errors),
        "synced": synced,
        "errors": errors,
    }
