"""Goal handlers. Importing the package compiles nothing; call register_goal."""

from .graph import invoke_goal, register_goal, resume_goal, run_goal

__all__ = ["invoke_goal", "register_goal", "resume_goal", "run_goal"]
