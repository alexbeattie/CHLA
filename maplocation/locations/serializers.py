from rest_framework import serializers
from decimal import Decimal, ROUND_HALF_UP, InvalidOperation
from .utils.geocode import geocode_address
from .hmgl_corrections import public_location

# from rest_framework_gis.serializers import GeoFeatureModelSerializer
from .models import (
    Location,
    LocationCategory,
    RegionalCenter,
    # Provider model removed - use ProviderV2
    LocationImage,
    LocationReview,
    FundingSource,
    InsuranceCarrier,
    ServiceDeliveryModel,
    ProviderFundingSource,
    ProviderInsuranceCarrier,
    ProviderServiceModel,
    ProviderRegionalCenter,
    ProviderV2,
    HMGLLocation,
)


class LocationCategorySerializer(serializers.ModelSerializer):
    class Meta:
        model = LocationCategory
        fields = "__all__"


class LocationImageSerializer(serializers.ModelSerializer):
    class Meta:
        model = LocationImage
        fields = ["id", "image", "caption", "is_primary"]


class LocationReviewSerializer(serializers.ModelSerializer):
    class Meta:
        model = LocationReview
        fields = ["id", "name", "rating", "comment", "created_at"]


class LocationSerializer(serializers.ModelSerializer):
    category_name = serializers.ReadOnlyField(source="category.name")
    images = LocationImageSerializer(many=True, read_only=True)
    reviews = LocationReviewSerializer(many=True, read_only=True)
    average_rating = serializers.SerializerMethodField()

    class Meta:
        model = Location
        fields = [
            "id",
            "name",
            "address",
            "city",
            "state",
            "zip_code",
            "latitude",
            "longitude",
            "description",
            "phone",
            "website",
            "email",
            "is_active",
            "category",
            "category_name",
            "created_at",
            "updated_at",
            "rating",
            "price_level",
            "hours_of_operation",
            "has_parking",
            "is_accessible",
            "images",
            "reviews",
            "average_rating",
        ]

    def get_average_rating(self, obj):
        if obj.reviews.exists():
            return (
                sum(review.rating for review in obj.reviews.all()) / obj.reviews.count()
            )
        return 0


# Enhanced RegionalCenter serializer with service area info
class RegionalCenterSerializer(serializers.ModelSerializer):
    served_providers = serializers.SerializerMethodField()
    service_area_geojson = serializers.SerializerMethodField()
    has_service_area = serializers.SerializerMethodField()
    distance = serializers.SerializerMethodField()
    zip_codes = serializers.JSONField(required=False, allow_null=True)
    service_areas = serializers.JSONField(required=False, allow_null=True)

    class Meta:
        model = RegionalCenter
        fields = [
            "id",
            "regional_center",
            "office_type",
            "address",
            "suite",
            "city",
            "state",
            "zip_code",
            "telephone",
            "website",
            "county_served",
            "los_angeles_health_district",
            "latitude",
            "longitude",
            "service_radius_miles",
            "has_service_area",
            "service_area_geojson",
            "served_providers",
            "distance",  # Distance in miles (when using PostGIS queries)
            "zip_codes",  # Array of ZIP codes served
            "service_areas",  # Array of cities/communities served
        ]

    def to_representation(self, instance):
        """Ensure zip_codes and service_areas are always included"""
        data = super().to_representation(instance)
        # Ensure these fields are always present, even if NULL
        if "zip_codes" not in data or data["zip_codes"] is None:
            data["zip_codes"] = []
        if "service_areas" not in data or data["service_areas"] is None:
            data["service_areas"] = []
        return data

    def get_served_providers(self, obj):
        """Get providers served by this regional center"""
        try:
            relationships = ProviderRegionalCenter.objects.filter(
                regional_center=obj
            ).select_related("provider")
            return [
                {
                    "id": rel.provider.id,
                    "name": rel.provider.name,
                    "is_primary": rel.is_primary,
                }
                for rel in relationships
            ]
        except:
            return []

    def get_service_area_geojson(self, obj):
        """Get the service area as GeoJSON"""
        return obj.get_service_area_as_geojson()

    def get_has_service_area(self, obj):
        """Check if this regional center has a service area polygon"""
        return obj.service_area is not None

    def get_distance(self, obj):
        """Get distance in miles if available from PostGIS query"""
        if hasattr(obj, "distance") and obj.distance is not None:
            # Distance is already converted to miles in the view
            return round(float(obj.distance), 2)
        return None


# GeoJSON serializer for regional centers with full geospatial data
class GeoJSONRegionalCenterSerializer(serializers.Serializer):
    """Serializer that returns proper GeoJSON Feature objects for regional centers"""

    def to_representation(self, obj):
        geojson_data = obj.get_service_area_as_geojson()

        if geojson_data:
            return {
                "type": "Feature",
                "geometry": geojson_data,
                "properties": {
                    "id": obj.id,
                    "regional_center": obj.regional_center,
                    "county_served": obj.county_served,
                    "office_type": obj.office_type,
                    "address": obj.address,
                    "city": obj.city,
                    "state": obj.state,
                    "zip_code": obj.zip_code,
                    "telephone": obj.telephone,
                    "website": obj.website,
                },
            }
        return None


# Simplified serializer for service areas only (for map overlays)
class ServiceAreaSerializer(serializers.Serializer):
    """Serializer that returns proper GeoJSON Feature objects for service areas only"""

    def to_representation(self, obj):
        geojson_data = obj.get_service_area_as_geojson()

        if geojson_data:
            return {
                "type": "Feature",
                "geometry": geojson_data,
                "properties": {
                    "id": obj.id,
                    "center_name": obj.regional_center,
                    "county_served": obj.county_served,
                    "service_radius_miles": obj.service_radius_miles,
                },
            }
        return None


# New serializers for the funding and service models
class FundingSourceSerializer(serializers.ModelSerializer):
    class Meta:
        model = FundingSource
        fields = ["id", "name", "description"]


class InsuranceCarrierSerializer(serializers.ModelSerializer):
    class Meta:
        model = InsuranceCarrier
        fields = ["id", "name", "description"]


class ServiceDeliveryModelSerializer(serializers.ModelSerializer):
    class Meta:
        model = ServiceDeliveryModel
        fields = ["id", "name", "description"]


# Relationship serializers
class ProviderFundingSourceSerializer(serializers.ModelSerializer):
    funding_source_name = serializers.ReadOnlyField(source="funding_source.name")

    class Meta:
        model = ProviderFundingSource
        fields = ["id", "provider", "funding_source", "funding_source_name"]


class ProviderInsuranceCarrierSerializer(serializers.ModelSerializer):
    insurance_carrier_name = serializers.ReadOnlyField(source="insurance_carrier.name")

    class Meta:
        model = ProviderInsuranceCarrier
        fields = ["id", "provider", "insurance_carrier", "insurance_carrier_name"]


class ProviderServiceModelSerializer(serializers.ModelSerializer):
    service_model_name = serializers.ReadOnlyField(source="service_model.name")

    class Meta:
        model = ProviderServiceModel
        fields = ["id", "provider", "service_model", "service_model_name"]


# ProviderRegionalCenter relationship serializer
class ProviderRegionalCenterSerializer(serializers.ModelSerializer):
    provider_name = serializers.CharField(source="provider.name", read_only=True)
    regional_center_name = serializers.CharField(
        source="regional_center.regional_center", read_only=True
    )

    class Meta:
        model = ProviderRegionalCenter
        fields = [
            "id",
            "provider",
            "regional_center",
            "is_primary",
            "notes",
            "created_at",
            "provider_name",
            "regional_center_name",
        ]


# Enhanced Provider serializer with regional centers
# REMOVED: Old ProviderSerializer - Use ProviderV2Serializer instead


# ProviderV2 serializer with enum array support
class ProviderV2Serializer(serializers.ModelSerializer):
    # Read-only computed fields for compatibility
    city = serializers.ReadOnlyField()
    state = serializers.ReadOnlyField()
    zip_code = serializers.ReadOnlyField()

    # Convert DecimalField to float for mobile clients
    latitude = serializers.SerializerMethodField()
    longitude = serializers.SerializerMethodField()
    age_groups_served = serializers.ReadOnlyField()
    diagnoses_served = serializers.ReadOnlyField()
    website_domain = serializers.ReadOnlyField()
    areas = serializers.ReadOnlyField()
    specializations = serializers.ReadOnlyField()
    services = serializers.ReadOnlyField()
    coverage_areas = serializers.ReadOnlyField()

    # New normalized insurance field
    insurance_carriers = serializers.ReadOnlyField(source="insurance_carriers_list")

    # Distance field (dynamically added when using PostGIS queries)
    distance = serializers.SerializerMethodField()

    # Optional: Include related regional centers
    serving_regional_centers = serializers.SerializerMethodField()

    class Meta:
        model = ProviderV2
        fields = [
            "id",
            "name",
            "type",
            "phone",
            "email",
            "website",
            "description",
            "latitude",
            "longitude",
            "address",
            "insurance_accepted",  # Legacy field (kept for backward compatibility)
            "insurance_carriers",  # NEW: Normalized insurance from relationships
            "age_groups",  # NEW: Direct JSON field
            "diagnoses_treated",  # NEW: Direct JSON field
            "therapy_types",  # NEW: Direct JSON field
            "created_at",
            "updated_at",
            # Computed fields for frontend compatibility
            "city",
            "state",
            "zip_code",
            "age_groups_served",
            "diagnoses_served",
            "website_domain",
            "areas",
            "specializations",
            "services",
            "coverage_areas",
            "serving_regional_centers",
            "distance",  # Distance in miles (when using PostGIS queries)
        ]

    def get_latitude(self, obj):
        """Convert DecimalField to float for JSON serialization"""
        if obj.latitude is not None:
            return float(obj.latitude)
        return None

    def get_longitude(self, obj):
        """Convert DecimalField to float for JSON serialization"""
        if obj.longitude is not None:
            return float(obj.longitude)
        return None

    def get_distance(self, obj):
        """Get distance in miles if available from PostGIS query"""
        if hasattr(obj, "distance") and obj.distance is not None:
            # Distance is already converted to miles in the view
            return round(float(obj.distance), 2)
        return None

    def get_serving_regional_centers(self, obj):
        """Get regional centers serving this provider"""
        return []  # Temporarily simplified

    def to_representation(self, instance):
        """
        Override to add default values for NULL diagnoses_treated and age_groups.
        This allows the interface to work while admin fills in real data.
        """
        data = super().to_representation(instance)

        # A recreation listing with no age or diagnosis details must not
        # advertise "All Ages" or treatment of "Other" diagnoses.
        if instance.type == "Adaptive recreation":
            return data

        # Default diagnoses_treated to ["Other"] if NULL or empty
        if not data.get("diagnoses_treated"):
            data["diagnoses_treated"] = ["Other"]

        # Default age_groups to ["All Ages"] if NULL or empty
        if not data.get("age_groups"):
            data["age_groups"] = ["All Ages"]

        return data


# ProviderV2 write serializer
class ProviderV2WriteSerializer(serializers.ModelSerializer):
    def validate_latitude(self, value):
        if value in (None, ""):
            return None
        try:
            dec = Decimal(str(value)).quantize(
                Decimal("0.000001"), rounding=ROUND_HALF_UP
            )
            return dec
        except (InvalidOperation, ValueError, TypeError):
            return value

    def validate_longitude(self, value):
        if value in (None, ""):
            return None
        try:
            dec = Decimal(str(value)).quantize(
                Decimal("0.000001"), rounding=ROUND_HALF_UP
            )
            return dec
        except (InvalidOperation, ValueError, TypeError):
            return value

    def validate(self, attrs):
        # If address is provided but no coordinates, try to geocode
        address = attrs.get("address")
        lat = attrs.get("latitude")
        lng = attrs.get("longitude")
        if address and (lat is None or lng is None):
            coords = geocode_address(address)
            if coords:
                attrs["latitude"], attrs["longitude"] = coords

        # Normalize coordinate precision to fit model constraints
        def normalize(value):
            if value is None or value == "":
                return None
            try:
                dec = Decimal(str(value)).quantize(
                    Decimal("0.000001"), rounding=ROUND_HALF_UP
                )
                return dec
            except (InvalidOperation, ValueError, TypeError):
                return value

        attrs["latitude"] = normalize(attrs.get("latitude"))
        attrs["longitude"] = normalize(attrs.get("longitude"))
        return attrs

    class Meta:
        model = ProviderV2
        fields = [
            "name",
            "type",
            "phone",
            "email",
            "website",
            "description",
            "address",
            "latitude",
            "longitude",
            "insurance_accepted",
            "age_groups",
            "diagnoses_treated",
            "therapy_types",
        ]


# Provider serializer for write operations (create, update, delete)
# REMOVED: Old ProviderWriteSerializer and ProviderGeoSerializer
# Use ProviderV2WriteSerializer instead


# ============================================================================
# HMGL (Help Me Grow LA) Location Serializers
# ============================================================================


class HMGLLocationSerializer(serializers.ModelSerializer):
    """Serializer for Help Me Grow LA locations from hmgl.location table"""

    # Computed fields
    full_address = serializers.ReadOnlyField()
    primary_phone = serializers.ReadOnlyField()

    # Distance field (dynamically added for proximity searches)
    distance = serializers.SerializerMethodField()

    # Cleaned fields
    hours_clean = serializers.SerializerMethodField()
    description_clean = serializers.SerializerMethodField()
    primary_phone_clean = serializers.SerializerMethodField()

    def to_representation(self, obj):
        return super().to_representation(public_location(obj))

    class Meta:
        model = HMGLLocation
        fields = [
            "location_id",
            "name",
            "phones",
            "hours",
            "hours_clean",
            "email",
            "description_html",
            "description_clean",
            "organization",
            "is_county",
            "operated_by_label",
            "address1",
            "address2",
            "city",
            "state",
            "zip",
            "url",
            "imgurl",
            "latitude",
            "longitude",
            "friendly_url",
            "phone_list",
            "hour_list",
            "distance_miles",
            "custom_attributes",
            "programs",
            "tags",
            "tag_types",
            # Computed fields
            "full_address",
            "primary_phone",
            "primary_phone_clean",
            "distance",
        ]

    def get_distance(self, obj):
        """Get distance in miles if available from query"""
        if hasattr(obj, "calculated_distance") and obj.calculated_distance is not None:
            return round(float(obj.calculated_distance), 2)
        return obj.distance_miles

    def get_hours_clean(self, obj):
        """Strip HTML and format hours nicely"""
        import re

        if obj.hours:
            # Replace <br> with newline, strip other tags
            clean = re.sub(r"<br\s*/?>", "\n", obj.hours)
            clean = re.sub(r"<[^>]+>", "", clean)
            # Split on semicolons and format as lines
            parts = [p.strip() for p in clean.split(";") if p.strip()]
            if len(parts) > 1:
                return "\n".join(parts)
            return clean.strip()
        # Fall back to hour_list if available
        if obj.hour_list:
            return "\n".join(obj.hour_list)
        return None

    def get_description_clean(self, obj):
        """Strip HTML from description field"""
        import re

        if obj.description_html:
            clean = re.sub(r"<br\s*/?>", "\n", obj.description_html)
            clean = re.sub(r"<[^>]+>", "", clean)
            return clean.strip()
        return None

    def get_primary_phone_clean(self, obj):
        """Extract and format phone numbers - one per line"""
        import re

        # Prefer the phones field (phone_list is often incorrectly split)
        if obj.phones:
            # Decode HTML entities first
            phones = obj.phones.replace("&amp;", "&")

            # Find all phone entries: text followed by phone number in format (xxx) xxx-xxxx
            pattern = r"([^,]*?\(\d{3}\)\s*\d{3}[-.]?\d{4})"
            matches = re.findall(pattern, phones)

            if matches:
                # Clean up each match
                cleaned = [m.strip().strip(",").strip() for m in matches]
                return "\n".join(cleaned)

            # Fallback: just return the phones field cleaned
            return phones

        # Fall back to phone_list if phones is empty
        if obj.phone_list and len(obj.phone_list) > 0:
            # Filter out fragments that don't contain phone numbers
            valid = [p for p in obj.phone_list if re.search(r"\(\d{3}\)", p)]
            if valid:
                return "\n".join(valid)

        return None


class HMGLLocationListSerializer(serializers.ModelSerializer):
    """Lightweight serializer for list views (excludes heavy fields)"""

    full_address = serializers.ReadOnlyField()
    primary_phone = serializers.ReadOnlyField()

    def to_representation(self, obj):
        return super().to_representation(public_location(obj))

    class Meta:
        model = HMGLLocation
        fields = [
            "location_id",
            "name",
            "organization",
            "city",
            "state",
            "zip",
            "latitude",
            "longitude",
            "full_address",
            "primary_phone",
            "tags",
            "programs",
        ]


class HMGLLocationGeoJSONSerializer(serializers.Serializer):
    """Serializer that returns GeoJSON Feature format for mapping"""

    def to_representation(self, obj):
        obj = public_location(obj)
        if obj.latitude and obj.longitude:
            return {
                "type": "Feature",
                "geometry": {
                    "type": "Point",
                    "coordinates": [obj.longitude, obj.latitude],
                },
                "properties": {
                    "id": obj.location_id,
                    "name": obj.name,
                    "organization": obj.organization,
                    "address": obj.full_address,
                    "city": obj.city,
                    "state": obj.state,
                    "zip": obj.zip,
                    "phone": obj.primary_phone,
                    "url": obj.url,
                    "programs": obj.programs,
                    "tags": obj.tags,
                },
            }
        return None

