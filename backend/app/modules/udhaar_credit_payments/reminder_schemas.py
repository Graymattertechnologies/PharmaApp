from datetime import datetime

from pydantic import BaseModel


class UdhaarReminderOut(BaseModel):
    id: str
    customer_id: str
    amount_at_send: float
    sent_at: datetime


class UdhaarReminderStatusOut(BaseModel):
    customer_id: str
    sent_at: datetime


class UdhaarReminderStatusListOut(BaseModel):
    items: list[UdhaarReminderStatusOut]
