"""
Tests for API endpoints.
"""

import pytest
from django.urls import reverse

from locations.models import Location, LocationCategory


@pytest.mark.django_db
class TestRegionalCenterAPI:
    """Tests for Regional Center API endpoints."""

    def test_list_regional_centers(self, api_client, sample_regional_center):
        """Test listing regional centers."""
        url = reverse("regionalcenter-list")
        response = api_client.get(url)
        assert response.status_code == 200
        data = response.json()
        assert data["count"] >= 1

    def test_get_regional_center_detail(self, api_client, sample_regional_center):
        """Test getting regional center detail."""
        url = reverse("regionalcenter-detail", args=[sample_regional_center.id])
        response = api_client.get(url)
        assert response.status_code == 200
        data = response.json()
        assert data["regional_center"] == "Test Regional Center"

    def test_service_area_boundaries(self, api_client, sample_regional_center):
        """Test service area boundaries endpoint."""
        url = reverse("regionalcenter-service-area-boundaries")
        response = api_client.get(url)
        assert response.status_code == 200
        data = response.json()
        assert data["type"] == "FeatureCollection"
        assert "features" in data


@pytest.mark.django_db
class TestProviderAPI:
    """Tests for Provider API endpoints."""

    def test_list_providers(self, api_client, sample_provider):
        """Test listing providers."""
        url = reverse("providers-v2-list")
        response = api_client.get(url)
        assert response.status_code == 200
        data = response.json()
        assert data["count"] >= 1

    def test_get_provider_detail(self, api_client, sample_provider):
        """Test getting provider detail."""
        url = reverse("providers-v2-detail", args=[sample_provider.id])
        response = api_client.get(url)
        assert response.status_code == 200
        data = response.json()
        assert data["name"] == "Test Provider"

    def test_comprehensive_search(self, api_client, sample_provider):
        """Test comprehensive provider search."""
        url = reverse("providers-v2-comprehensive-search")
        response = api_client.get(url, {"q": "Test"})
        assert response.status_code == 200
        data = response.json()
        assert len(data) >= 1

    def test_comprehensive_search_with_location(self, api_client, sample_provider):
        """Test comprehensive search with location."""
        url = reverse("providers-v2-comprehensive-search")
        response = api_client.get(
            url, {"lat": "34.0522", "lng": "-118.2437", "radius": "10"}
        )
        assert response.status_code == 200
        data = response.json()
        assert isinstance(data, list)


@pytest.mark.django_db
class TestLocationAPI:
    """Tests for Location API endpoints."""

    def test_list_playground_locations(self, api_client):
        """Test listing inclusive playground locations."""
        category = LocationCategory.objects.create(name="Inclusive Playgrounds")
        Location.objects.create(
            name="Test Playground",
            address="123 Play St",
            city="Los Angeles",
            state="CA",
            zip_code="90001",
            latitude=34.0522,
            longitude=-118.2437,
            category=category,
            is_accessible=True,
        )

        url = reverse("location-list")
        response = api_client.get(url, {"category": category.id})

        assert response.status_code == 200
        data = response.json()
        assert data["count"] == 1
        assert data["results"][0]["name"] == "Test Playground"


@pytest.mark.django_db
class TestProviderDistance:
    center = {"lat": 34.0522, "lng": -118.2437}

    @pytest.mark.parametrize("action", ["nearby", "comprehensive-search"])
    def test_radius_and_order(self, api_client, sample_provider, action):
        from locations.models import ProviderV2

        far, near, outside = [
            ProviderV2.objects.create(name=name, latitude=lat, longitude=self.center["lng"])
            for name, lat in [("A far", 34.07), ("Z near", 34.0622), ("Outside", 34.09)]
        ]
        ProviderV2.objects.filter(pk=near.pk).update(location=None)
        url = reverse("providers-v2-" + action)
        response = api_client.get(url, {**self.center, "radius": 2})
        assert response.status_code == 200
        rows = response.json()
        assert [row["name"] for row in rows] == [sample_provider.name, near.name, far.name]
        assert rows[0]["distance"] == 0
        assert rows[1]["distance"] == pytest.approx(0.69, abs=0.01)
        if action == "nearby":
            assert api_client.get(url, {**self.center, "limit": 1}).json() == rows[:1]
        else:
            assert api_client.get(url, {**self.center, "q": "near"}).json() == rows[1:2]
            assert api_client.get(url, {**self.center, "q": "absent"}).json() == []
            assert len(api_client.get(url, {"q": ""}).json()) == 4

    @pytest.mark.parametrize("action", ["nearby", "comprehensive-search"])
    @pytest.mark.parametrize("params", [
        {"lat": 34}, {"lng": -118}, {"lat": "", "lng": ""},
        {"lat": "nan", "lng": 0}, {"lat": 91, "lng": 0}, {"lat": 0, "lng": -181},
        *[{"lat": 34, "lng": -118, "radius": r} for r in ["inf", "nan", "bad", 0, -1]],
    ])
    def test_invalid_spatial_query(self, api_client, action, params):
        assert api_client.get(reverse("providers-v2-" + action), params).status_code == 400

    def test_geocoded_search_preserves_filters(self, api_client, sample_provider, monkeypatch):
        from locations.models import RegionalCenter

        monkeypatch.setattr(RegionalCenter, "geocode_address", lambda location: (34.0522, -118.2437))
        url = reverse("providers-v2-comprehensive-search")
        response = api_client.get(url, {"location": "90012", "insurance": "Test Insurance"})
        assert response.status_code == 200
        assert [row["id"] for row in response.json()] == [str(sample_provider.pk)]
        assert response.json()[0]["distance"] == 0

    def test_nearest_survives_result_cap(self, api_client, sample_provider):
        from locations.models import ProviderV2

        for i in range(1001):
            ProviderV2.objects.create(name=f"A provider {i}", latitude=34.06, longitude=-118.2437)
        url = reverse("providers-v2-comprehensive-search")
        response = api_client.get(url, self.center)
        assert response.status_code == 200
        rows = response.json()
        assert len(rows) == 1000
        assert rows[0]["id"] == str(sample_provider.pk)
        assert [row["id"] for row in rows[1:]] == sorted(row["id"] for row in rows[1:])
