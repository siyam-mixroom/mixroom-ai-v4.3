"""Structured upload errors retaining the internal protocol's exception contracts."""


class UploadError(ValueError):
    def __init__(self, code, message, status=409):
        super().__init__(message)
        self.code, self.status = code, status


class UploadDenied(PermissionError):
    def __init__(self, code, message, status=403):
        super().__init__(message)
        self.code, self.status = code, status


class UploadMissing(FileNotFoundError):
    def __init__(self, code, message, status=404):
        super().__init__(message)
        self.code, self.status = code, status
