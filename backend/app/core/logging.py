"""Structured logging configuration for the pharmacy modular monolith."""

import logging
import sys


def setup_logging(level: int = logging.INFO) -> None:
    """Configure unified logging format across modules."""
    format_string = "[%(asctime)s] [%(levelname)s] [%(name)s] %(message)s"
    logging.basicConfig(
        level=level,
        format=format_string,
        datefmt="%Y-%m-%d %H:%M:%S",
        stream=sys.stdout,
        force=True,
    )


def get_logger(name: str) -> logging.Logger:
    """Return a module-scoped logger."""
    return logging.getLogger(f"pharmacy.{name}")

