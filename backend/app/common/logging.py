"""Centralized logging configuration without credential or secret leakage."""

import logging
import sys


def setup_logging(level: int = logging.INFO) -> None:
    """Configures structured format for application logging."""
    handler = logging.StreamHandler(sys.stdout)
    formatter = logging.Formatter(
        fmt="%(asctime)s [%(levelname)s] %(name)s: %(message)s",
        datefmt="%Y-%m-%d %H:%M:%S",
    )
    handler.setFormatter(formatter)

    root_logger = logging.getLogger()
    if not root_logger.handlers:
        root_logger.addHandler(handler)
    root_logger.setLevel(level)


def get_logger(name: str) -> logging.Logger:
    """Returns a module-level logger."""
    return logging.getLogger(name)

