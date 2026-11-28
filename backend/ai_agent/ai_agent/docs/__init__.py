"""Approved customer knowledge ingestion and read-only retrieval."""

from .chunk import Chunk, Faq, load_corpus
from .search import Hit, MemoryDocStore, lookup, search_documents

__all__ = ["Chunk", "Faq", "Hit", "MemoryDocStore", "load_corpus", "lookup", "search_documents"]
