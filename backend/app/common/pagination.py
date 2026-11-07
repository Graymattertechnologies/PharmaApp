"""Standard pagination parameters and generic response model."""

from typing import Generic, List, TypeVar
from pydantic import BaseModel, Field

T = TypeVar("T")


class PaginationParams:
    """Dependency helper for standard pagination query parameters."""

    def __init__(
        self,
        page: int = 1,
        page_size: int = 20,
    ):
        self.page = max(1, page)
        self.page_size = min(100, max(1, page_size))

    @property
    def skip(self) -> int:
        return (self.page - 1) * self.page_size

    @property
    def limit(self) -> int:
        return self.page_size


class PaginatedResponse(BaseModel, Generic[T]):
    """Standard pagination wrapper for list endpoints."""

    items: List[T] = Field(default_factory=list, description="Page items")
    total: int = Field(..., description="Total count across all pages")
    page: int = Field(..., description="Current page number (1-based)")
    page_size: int = Field(..., description="Number of items requested per page")
    has_next: bool = Field(..., description="Whether subsequent pages exist")

    @classmethod
    def create(cls, items: List[T], total: int, page: int, page_size: int) -> "PaginatedResponse[T]":
        has_next = (page * page_size) < total
        return cls(
            items=items,
            total=total,
            page=page,
            page_size=page_size,
            has_next=has_next,
        )

