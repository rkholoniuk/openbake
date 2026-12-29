import pytest

from openbake.setup.models import Installation


@pytest.fixture
def installation(db):
    return Installation.objects.create(id="0" * 32, epoch="1" * 32)
