import io
import math
from urllib.parse import quote
from datetime import datetime

import openpyxl
import pytz
from fastapi import APIRouter, Depends, Request, UploadFile, File, Form, Query
from fastapi.responses import HTMLResponse, RedirectResponse
from sqlalchemy.orm import Session
from sqlalchemy import func
from core.database import get_db
from core.templates import templates
from models.user import User
from models.customer import Customer
from models.activity_log import ActivityLog

router = APIRouter(tags=["Customer Management"])


def _require_admin(request: Request, db: Session):
    user_id = request.session.get("user_id")
    if not user_id:
        return None
    user = db.query(User).filter(User.id == user_id, User.role == "admin").first()
    return user


@router.get("/customers", response_class=HTMLResponse, name="customers")
def customer_list(
    request: Request,
    db: Session = Depends(get_db),
    page: int = Query(default=1, ge=1),
    status: str = Query(default=None),
    agent_id: int = Query(default=None),
    search: str = Query(default=None),
):
    """Customer list page with filters and pagination."""
    current_user = _require_admin(request, db)
    if not current_user:
        return RedirectResponse("/login", status_code=302)

    per_page = 20
    query = db.query(Customer)

    if status:
        query = query.filter(Customer.status == status)
    if agent_id:
        query = query.filter(Customer.assigned_agent_id == agent_id)
    if search:
        query = query.filter(Customer.name.ilike(f"%{search}%"))

    total = query.count()
    total_pages = math.ceil(total / per_page) if total > 0 else 1
    if page > total_pages:
        page = total_pages

    customers = (
        query.order_by(Customer.created_at.desc())
        .offset((page - 1) * per_page)
        .limit(per_page)
        .all()
    )

    agents = db.query(User).filter(User.role == "agent", User.is_active == True).all()

    # Get success/error from query params
    success = request.query_params.get("success")
    error = request.query_params.get("error")

    return templates.TemplateResponse(
        request,
        "customers/list.html",
        {
            "current_user": current_user,
            "customers": customers,
            "agents": agents,
            "page": page,
            "total_pages": total_pages,
            "total": total,
            "status_filter": status,
            "agent_filter": agent_id,
            "search": search or "",
            "success": success,
            "error": error,
        },
    )


@router.post("/customers/upload")
async def upload_customers(
    request: Request,
    file: UploadFile = File(...),
    agent_id: int = Form(None),
    db: Session = Depends(get_db),
):
    """Upload customers from Excel file."""
    current_user = _require_admin(request, db)
    if not current_user:
        return RedirectResponse("/login", status_code=302)

    filename = (file.filename or "").lower()
    if not filename.endswith(".xlsx"):
        return RedirectResponse(
            f"/customers?error={quote('Format file harus .xlsx')}",
            status_code=302,
        )

    try:
        contents = await file.read()
        wb = openpyxl.load_workbook(io.BytesIO(contents), read_only=True, data_only=True)
        ws = wb.active
        rows = list(ws.iter_rows(values_only=True))
        wb.close()

        if len(rows) < 2:
            return RedirectResponse(
                f"/customers?error={quote('File kosong')}",
                status_code=302,
            )

        jakarta = pytz.timezone("Asia/Jakarta")
        batch_code = f"UPLOAD_{datetime.now(jakarta).strftime('%Y%m%d_%H%M%S')}"
        count = 0

        # Expected columns: nama, alamat, phone
        for row in rows[1:]:
            if all(v is None for v in row):
                continue

            name = str(row[0]).strip() if row[0] else None
            if not name:
                continue

            address = str(row[1]).strip() if len(row) > 1 and row[1] else None
            phone = str(row[2]).strip() if len(row) > 2 and row[2] else None

            customer = Customer(
                name=name,
                address=address,
                phone=phone,
                assigned_agent_id=agent_id if agent_id else None,
                upload_batch=batch_code,
                status="belum",
            )
            db.add(customer)
            count += 1

        # Log activity
        log = ActivityLog(
            user_id=current_user.id,
            action="upload_customer",
            detail=f"Upload {count} customers (batch: {batch_code})",
        )
        db.add(log)
        db.commit()

        return RedirectResponse(
            f"/customers?success={quote(f'Berhasil upload {count} customer (batch: {batch_code})')}",
            status_code=302,
        )

    except Exception as e:
        db.rollback()
        return RedirectResponse(
            f"/customers?error={quote(f'Gagal upload: {str(e)}')}",
            status_code=302,
        )


@router.post("/customers/assign")
def assign_customer(
    request: Request,
    customer_ids: str = Form(...),
    agent_id: int = Form(...),
    db: Session = Depends(get_db),
):
    """Assign customers to an agent."""
    current_user = _require_admin(request, db)
    if not current_user:
        return RedirectResponse("/login", status_code=302)

    ids = [int(x.strip()) for x in customer_ids.split(",") if x.strip().isdigit()]
    if not ids:
        return RedirectResponse(
            f"/customers?error={quote('Tidak ada customer yang dipilih')}",
            status_code=302,
        )

    agent = db.query(User).filter(User.id == agent_id, User.role == "agent").first()
    if not agent:
        return RedirectResponse(
            f"/customers?error={quote('Agent tidak ditemukan')}",
            status_code=302,
        )

    updated = (
        db.query(Customer)
        .filter(Customer.id.in_(ids))
        .update({"assigned_agent_id": agent_id}, synchronize_session="fetch")
    )

    log = ActivityLog(
        user_id=current_user.id,
        action="assign_customer",
        detail=f"Assign {updated} customers ke agent {agent.name}",
    )
    db.add(log)
    db.commit()

    return RedirectResponse(
        f"/customers?success={quote(f'Berhasil assign {updated} customer ke {agent.name}')}",
        status_code=302,
    )


@router.post("/customers/{customer_id}/delete")
def delete_customer(
    customer_id: int,
    request: Request,
    db: Session = Depends(get_db),
):
    """Delete a customer."""
    current_user = _require_admin(request, db)
    if not current_user:
        return RedirectResponse("/login", status_code=302)

    customer = db.query(Customer).filter(Customer.id == customer_id).first()
    if not customer:
        return RedirectResponse(
            f"/customers?error={quote('Customer tidak ditemukan')}",
            status_code=302,
        )

    name = customer.name
    db.delete(customer)

    log = ActivityLog(
        user_id=current_user.id,
        action="delete_customer",
        detail=f"Hapus customer: {name}",
    )
    db.add(log)
    db.commit()

    return RedirectResponse(
        f"/customers?success={quote(f'Customer {name} berhasil dihapus')}",
        status_code=302,
    )
