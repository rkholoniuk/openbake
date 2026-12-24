from django.db import models


class Installation(models.Model):
    """One row: this installation's identity and recovery epoch (ui-roadmap.md 4.1,
    security-architecture.md 8). Written only by the migrate service."""

    id = models.CharField(primary_key=True, max_length=32)
    epoch = models.CharField(max_length=32)
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        db_table = "installation"

    def __str__(self) -> str:
        return self.id
