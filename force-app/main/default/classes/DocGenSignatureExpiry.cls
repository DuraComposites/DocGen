// Modified by Dura Composites Ltd.
/**
 * Single source of truth for signature-link expiration.
 *
 * Requests stamp Expires_At__c at send/resend time (org default from
 * DocGen_Settings__c.Signature_Expiration_Days__c, or a per-send override).
 * Enforcement everywhere goes through isExpired(). Requests created before the
 * field existed have a null Expires_At__c and keep the legacy 48-hour lifetime
 * from CreatedDate — deliberately NOT the new setting, so upgrading the package
 * never silently shortens or lengthens in-flight links.
 */
public with sharing class DocGenSignatureExpiry {
    /** Pre-Expires_At__c requests live this long from CreatedDate. Do not change. */
    @TestVisible
    private static final Integer LEGACY_EXPIRATION_HOURS = 48;

    private static final Integer DEFAULT_DAYS = 2;
    private static final Integer MAX_DAYS = 365;

    /** Org default from settings, clamped to 1–365; 2 days when unset. */
    public static Integer defaultDays() {
        DocGen_Settings__c s = DocGen_Settings__c.getOrgDefaults();
        Decimal configured = s != null ? s.Signature_Expiration_Days__c : null;
        if (configured == null || configured < 1 || configured > MAX_DAYS) {
            return DEFAULT_DAYS;
        }
        return configured.intValue();
    }

    public static Integer defaultHours() {
        return defaultDays() * 24;
    }

    /**
     * Expiry timestamp for a request being sent now. overrideDays (per-send /
     * Flow input) wins when valid; otherwise the org default applies.
     */
    public static Datetime computeExpiry(Integer overrideDays) {
        Integer days = (overrideDays != null &&
            overrideDays >= 1 &&
            overrideDays <= MAX_DAYS)
            ? overrideDays
            : defaultDays();
        return System.now().addHours(days * 24);
    }

    /**
     * The one expiration check. Pass the request's stamped Expires_At__c and the
     * record's CreatedDate (request or signer — signers are created with their
     * request, so either works for the legacy fallback).
     */
    public static Boolean isExpired(Datetime expiresAt, Datetime createdDate) {
        if (expiresAt != null) {
            return expiresAt < System.now();
        }
        return createdDate != null && createdDate.addHours(LEGACY_EXPIRATION_HOURS) < System.now();
    }

    /**
     * Whole-hours lifetime for the {ExpirationHours} email token: hours from now
     * until expiresAt (minimum 1 so a nearly-expired link never says "0 hours"),
     * or the legacy 48 when no stamp exists.
     */
    public static Integer effectiveHours(Datetime expiresAt) {
        if (expiresAt == null) {
            return LEGACY_EXPIRATION_HOURS;
        }
        Long msLeft = expiresAt.getTime() - System.now().getTime();
        Integer hours = (Integer) (msLeft / (1000 * 60 * 60));
        return hours < 1 ? 1 : hours;
    }

    /**
     * Dura #23 — the moment the link stops working: the stamped Expires_At__c,
     * else the legacy CreatedDate + 48 h (the isExpired rule), else now + 48 h
     * when there is no request at all (matches effectiveHours).
     */
    public static Datetime effectiveExpiry(Datetime expiresAt, Datetime createdDate) {
        if (expiresAt != null) {
            return expiresAt;
        }
        Datetime base = createdDate != null ? createdDate : System.now();
        return base.addHours(LEGACY_EXPIRATION_HOURS);
    }

    @TestVisible
    private static final String DATE_FORMAT = 'EEEE d MMMM yyyy';
    @TestVisible
    private static final String DATE_TIME_FORMAT = 'EEEE d MMMM yyyy, HH:mm';

    /** {ExpirationDate}: "Friday 1 January 2027" in the org's default time zone. */
    public static String formatDate(Datetime moment) {
        return moment == null ? '' : moment.format(DATE_FORMAT, orgTimeZoneKey());
    }

    /** {ExpirationDateTime}: "Friday 1 January 2027, 14:30" in the org's default time zone. */
    public static String formatDateTime(Datetime moment) {
        return moment == null ? '' : moment.format(DATE_TIME_FORMAT, orgTimeZoneKey());
    }

    @TestVisible
    private static String orgTimeZoneCache;

    /**
     * The org's default time zone, not the running user's: these emails also go
     * out as the guest signer and the Automated Process user. Falls back to the
     * running user's zone if Organization cannot be read.
     */
    @TestVisible
    private static String orgTimeZoneKey() {
        if (orgTimeZoneCache != null) {
            return orgTimeZoneCache;
        }
        try {
            /* code-analyzer-suppress ApexFlsViolation, DatabaseOperationsMustUseWithSharing */
            List<Organization> orgs = [SELECT TimeZoneSidKey FROM Organization WITH SYSTEM_MODE LIMIT 1]; // NOPMD
            if (!orgs.isEmpty() && String.isNotBlank(orgs[0].TimeZoneSidKey)) {
                orgTimeZoneCache = orgs[0].TimeZoneSidKey;
            }
        } catch (Exception e) {
            System.debug(LoggingLevel.WARN, 'DocGen: could not read the org time zone: ' + e.getMessage());
        }
        if (orgTimeZoneCache == null) {
            orgTimeZoneCache = UserInfo.getTimeZone().getID();
        }
        return orgTimeZoneCache;
    }
}
