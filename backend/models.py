from datetime import datetime, timezone
from sqlalchemy import Boolean, Column, DateTime, ForeignKey, Integer, Numeric, Text
from sqlalchemy.orm import relationship

from database import Base


def utcnow() -> datetime:
    return datetime.now(timezone.utc)


class Branch(Base):
    __tablename__ = "branches"

    id = Column(Integer, primary_key=True, index=True)
    name = Column(Text, nullable=False)
    code = Column(Text, nullable=False, unique=True, index=True)
    mobile = Column(Text, nullable=False)
    email = Column(Text, nullable=False)
    address = Column(Text, nullable=False)
    city = Column(Text, nullable=False, default="Sivakasi")
    pincode = Column(Text, nullable=False, default="626123")
    hours = Column(Text, nullable=False, default="08:00 AM – 09:00 PM")
    status = Column(Text, nullable=False, default="Active")
    created_at = Column(DateTime(timezone=True), default=utcnow, nullable=False)


class User(Base):
    __tablename__ = "users"

    id = Column(Integer, primary_key=True, index=True)
    uid = Column(Text, nullable=False, unique=True)
    supabase_auth_id = Column(Text, nullable=True, unique=True, index=True)
    login_id = Column(Text, nullable=False, unique=True, index=True)
    email = Column(Text, nullable=False, index=True)
    name = Column(Text, nullable=False)
    phone = Column(Text, nullable=False, default="")
    role = Column(Text, nullable=False)  # admin | manager | collector
    password_hash = Column(Text, nullable=True)
    branch_id = Column(Integer, ForeignKey("branches.id", ondelete="SET NULL"), nullable=True)
    manager_id = Column(Integer, ForeignKey("users.id", ondelete="SET NULL"), nullable=True)
    status = Column(Text, nullable=False, default="Active")
    assigned_hq = Column(Text, nullable=True, default="Sivakasi Main Hub")
    last_login_at = Column(DateTime(timezone=True), default=utcnow, nullable=True)
    created_at = Column(DateTime(timezone=True), default=utcnow, nullable=False)


class Shop(Base):
    __tablename__ = "shops"

    id = Column(Integer, primary_key=True, index=True)
    code = Column(Text, nullable=False, unique=True)
    name = Column(Text, nullable=False)
    owner_name = Column(Text, nullable=False)
    phone = Column(Text, nullable=False)
    address = Column(Text, nullable=False)
    area = Column(Text, nullable=False, default="Sivakasi")
    pickup_hours = Column(Text, nullable=False, default="09:00 AM – 08:00 PM")
    branch_id = Column(Integer, ForeignKey("branches.id", ondelete="SET NULL"), nullable=True)
    manager_id = Column(Integer, ForeignKey("users.id", ondelete="SET NULL"), nullable=True)
    verified = Column(Boolean, nullable=False, default=True)
    status = Column(Text, nullable=False, default="Active")
    created_at = Column(DateTime(timezone=True), default=utcnow, nullable=False)


class Hub(Base):
    __tablename__ = "hubs"

    id = Column(Integer, primary_key=True, index=True)
    name = Column(Text, nullable=False)
    city = Column(Text, nullable=False)
    phone = Column(Text, nullable=False)
    address = Column(Text, nullable=False)
    status = Column(Text, nullable=False, default="Active")
    created_at = Column(DateTime(timezone=True), default=utcnow, nullable=False)


class Parcel(Base):
    __tablename__ = "parcels"

    id = Column(Integer, primary_key=True, index=True)
    tracking_id = Column(Text, nullable=False, unique=True, index=True)
    parcel_code = Column(Text, nullable=False, unique=True, index=True)
    entry_type = Column(Text, nullable=False, default="Office Entry")
    branch_id = Column(Integer, ForeignKey("branches.id", ondelete="SET NULL"), nullable=True)
    shop_id = Column(Integer, ForeignKey("shops.id", ondelete="SET NULL"), nullable=True)
    shop_name = Column(Text, nullable=False)
    sender_name = Column(Text, nullable=False)
    sender_mobile = Column(Text, nullable=False, default="")
    sender_address = Column(Text, nullable=False, default="")
    receiver_name = Column(Text, nullable=False)
    receiver_mobile = Column(Text, nullable=False)
    destination_type = Column(Text, nullable=False, default="Outside Chennai (Select Hub)")
    hub_id = Column(Integer, ForeignKey("hubs.id", ondelete="SET NULL"), nullable=True)
    destination_name = Column(Text, nullable=False)
    destination_address = Column(Text, nullable=False, default="")
    product_type = Column(Text, nullable=False, default="Crackers Box")
    description = Column(Text, nullable=False, default="Standard Parcel")
    category = Column(Text, nullable=False, default="Medium")
    quantity = Column(Integer, nullable=False, default=1)
    weight_kg = Column(Numeric(8, 2), nullable=False, default=1.0)
    length_cm = Column(Integer, nullable=False, default=20)
    width_cm = Column(Integer, nullable=False, default=20)
    height_cm = Column(Integer, nullable=False, default=15)
    rate_per_kg = Column(Integer, nullable=False, default=55)
    base_charge = Column(Integer, nullable=False, default=0)
    additional_charge = Column(Integer, nullable=False, default=0)
    total_charge = Column(Integer, nullable=False, default=0)
    status = Column(Text, nullable=False, default="Assigned")
    manager_id = Column(Integer, ForeignKey("users.id", ondelete="SET NULL"), nullable=True)
    collector_id = Column(Integer, ForeignKey("users.id", ondelete="SET NULL"), nullable=True)
    qr_ready = Column(Boolean, nullable=False, default=True)
    qr_token = Column(Text, nullable=True, unique=True, index=True)
    tracking_url = Column(Text, nullable=True)
    created_at = Column(DateTime(timezone=True), default=utcnow, nullable=False)
    updated_at = Column(DateTime(timezone=True), default=utcnow, onupdate=utcnow, nullable=False)

    events = relationship(
        "ParcelEvent",
        back_populates="parcel",
        cascade="all, delete-orphan",
        order_by="ParcelEvent.created_at",
    )


class ParcelEvent(Base):
    __tablename__ = "parcel_events"

    id = Column(Integer, primary_key=True, index=True)
    parcel_id = Column(Integer, ForeignKey("parcels.id", ondelete="CASCADE"), nullable=False, index=True)
    stage = Column(Text, nullable=False)
    description = Column(Text, nullable=False)
    location = Column(Text, nullable=False)
    actor_name = Column(Text, nullable=False)
    actor_role = Column(Text, nullable=False)
    scanned_url = Column(Text, nullable=True)
    scan_method = Column(Text, nullable=False, default="QR Tracking URL Scan")
    created_at = Column(DateTime(timezone=True), default=utcnow, nullable=False)

    parcel = relationship("Parcel", back_populates="events")


class PricingConfig(Base):
    __tablename__ = "pricing_config"

    id = Column(Integer, primary_key=True, index=True)
    product_types = Column(Text, nullable=False, default="Crackers Box, Sparklers Carton, Gift Box")
    small_rate = Column(Integer, nullable=False, default=40)
    medium_rate = Column(Integer, nullable=False, default=55)
    large_rate = Column(Integer, nullable=False, default=75)
    handling_charge = Column(Integer, nullable=False, default=30)
    max_weight_kg = Column(Integer, nullable=False, default=50)
    min_charge = Column(Integer, nullable=False, default=50)
    max_dimensions = Column(Text, nullable=False, default="120 × 90 × 90")
    updated_at = Column(DateTime(timezone=True), default=utcnow, nullable=False)


class MessageConfig(Base):
    __tablename__ = "message_configs"

    id = Column(Integer, primary_key=True, index=True)
    manager_id = Column(Integer, ForeignKey("users.id", ondelete="CASCADE"), nullable=True)
    template_name = Column(Text, nullable=False, default="Template A")
    sms_whatsapp_both = Column(Boolean, nullable=False, default=True)
    trigger_order_placed = Column(Boolean, nullable=False, default=True)
    trigger_parcel_packed = Column(Boolean, nullable=False, default=True)
    trigger_dispatched = Column(Boolean, nullable=False, default=True)
    trigger_in_transit = Column(Boolean, nullable=False, default=True)
    trigger_reached_destination = Column(Boolean, nullable=False, default=True)
    trigger_delivered = Column(Boolean, nullable=False, default=True)
    template_body = Column(Text, nullable=False)
    updated_at = Column(DateTime(timezone=True), default=utcnow, nullable=False)


class Notification(Base):
    __tablename__ = "notifications"

    id = Column(Integer, primary_key=True, index=True)
    role = Column(Text, nullable=False, index=True)  # admin | manager | collector
    user_id = Column(Integer, ForeignKey("users.id", ondelete="CASCADE"), nullable=True)
    type = Column(Text, nullable=False, default="parcel")
    title = Column(Text, nullable=False)
    body = Column(Text, nullable=False)
    read = Column(Boolean, nullable=False, default=False)
    created_at = Column(DateTime(timezone=True), default=utcnow, nullable=False)


class PasswordReset(Base):
    __tablename__ = "password_resets"

    id = Column(Integer, primary_key=True, index=True)
    identifier = Column(Text, nullable=False, index=True)
    role = Column(Text, nullable=False)
    otp_hash = Column(Text, nullable=False)
    expires_at = Column(DateTime(timezone=True), nullable=False)
    used = Column(Boolean, nullable=False, default=False)
    created_at = Column(DateTime(timezone=True), default=utcnow, nullable=False)
