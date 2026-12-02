/**
 * Dura Composites Ltd. (#29): draft documents.
 *
 * A user generating a PDF from a template that offers drafts (Offer_Draft__c) chooses
 * Draft (watermarked) or Final. A draft render:
 *   - prints the org's draft watermark (a Shared Asset named by
 *     DocGen_Settings__c.Draft_Watermark_Asset_Key__c) on every page, in place of the
 *     template's own watermark, through the renderer's full-page overlay
 *     (DocGenHtmlRenderer.overrideWatermarkCvId; DocGenService.applyWatermarkOverride
 *     reads activeWatermarkCvId() while a draft render is running);
 *   - saves the file as "DRAFT - <title>".
 *
 * Drafts never go into e-sign: the record-PDF attachment picker hides "DRAFT - " files and
 * DocGenSignatureAttachments.resolveForSend refuses them.
 *
 * Usage: begin(templateId, outputFormatOverride) before the render, end() in a finally.
 * begin throws DocGenException when the template doesn't offer drafts, the output isn't a
 * PDF, or no draft watermark is set, so a draft is never produced without its watermark.
 */
public with sharing class DocGenDraftDocuments {
    /** Prefix on every saved draft's title. Final files keep their normal name. */
    public static final String TITLE_PREFIX = 'DRAFT - ';

    public static final String MISSING_WATERMARK_MESSAGE = 'Set a draft watermark in DocGen → Assets → Draft watermark before generating a draft.';

    // The draft watermark's ContentVersion Id while a draft render runs in this transaction.
    private static String activeCvId;

    /** True while a draft render is running in this transaction. */
    public static Boolean isActive() {
        return activeCvId != null;
    }

    /** The draft watermark's ContentVersion Id while a draft render runs, else null. */
    public static String activeWatermarkCvId() {
        return activeCvId;
    }

    /**
     * Starts a draft render for the template: checks the template may produce a draft and
     * resolves the watermark. Throws DocGenException if it can't.
     */
    public static void begin(Id templateId, String outputFormatOverride) {
        activeCvId = validate(templateId, outputFormatOverride);
    }

    /** Ends the draft render. Always call it in a finally after begin. */
    public static void end() {
        activeCvId = null;
    }

    /**
     * Checks the template offers drafts and produces a PDF, and returns the draft
     * watermark's latest ContentVersion Id. Throws DocGenException otherwise.
     */
    public static String validate(Id templateId, String outputFormatOverride) {
        if (templateId == null) {
            throw new DocGenException('A template is required to generate a draft.');
        }
        DocGenFlsGuard.assertAccessible(
            DocGen_Template__c.sObjectType,
            new Set<String>{ 'Name', 'Type__c', 'Output_Format__c', 'Offer_Draft__c' }
        );
        /* code-analyzer-suppress ApexFlsViolation */
        List<DocGen_Template__c> templates = [
            SELECT Name, Type__c, Output_Format__c, Offer_Draft__c
            FROM DocGen_Template__c
            WHERE Id = :templateId
            WITH SYSTEM_MODE
            LIMIT 1
        ];
        if (templates.isEmpty()) {
            throw new DocGenException('Template not found.');
        }
        DocGen_Template__c t = templates[0];
        if (t.Offer_Draft__c != true) {
            throw new DocGenException(
                'The template "' + t.Name + '" does not offer drafts. Tick Offer Draft on the template to allow them.'
            );
        }
        if (!producesPdf(t.Type__c, t.Output_Format__c, outputFormatOverride)) {
            throw new DocGenException('Drafts are PDF only. Generate the template as a PDF to make a draft.');
        }
        String cvId = watermarkCvId();
        if (cvId == null) {
            throw new DocGenException(MISSING_WATERMARK_MESSAGE);
        }
        return cvId;
    }

    /**
     * Whether a template of this type and output format renders a PDF through the HTML
     * renderer (the only route that carries the watermark overlay). Word renders to PDF
     * when its output (or the override) is PDF; HTML and Canvas always render to PDF.
     * Fillable-PDF, PowerPoint and Excel templates can't be drafts.
     */
    public static Boolean producesPdf(String templateType, String outputFormat, String outputFormatOverride) {
        if (templateType == 'HTML' || templateType == 'Canvas') {
            return true;
        }
        if (templateType == 'Word') {
            String effective = String.isNotBlank(outputFormatOverride) ? outputFormatOverride : outputFormat;
            return effective == 'PDF';
        }
        return false;
    }

    /** The configured draft watermark's latest ContentVersion Id, or null if none. */
    public static String watermarkCvId() {
        String key = settingKey();
        if (String.isBlank(key)) {
            return null;
        }
        return DocGenService.resolveAssetCvIds(new Set<String>{ key }).get(key);
    }

    /** Prefixes a title with "DRAFT - " (once). */
    public static String draftTitle(String title) {
        String base = String.isBlank(title) ? 'Document' : title;
        return isDraftTitle(base) ? base : TITLE_PREFIX + base;
    }

    /** True when a file title marks a draft ("DRAFT - ", any case). */
    public static Boolean isDraftTitle(String title) {
        return title != null && title.trim().startsWithIgnoreCase(TITLE_PREFIX.trim());
    }

    private static String settingKey() {
        DocGen_Settings__c s = DocGen_Settings__c.getOrgDefaults();
        return s == null ? null : s.Draft_Watermark_Asset_Key__c;
    }

    // ---------------------------------------------------------------------
    // DocGen → Assets → Draft watermark
    // ---------------------------------------------------------------------

    /**
     * The current draft watermark and the image assets that can be chosen:
     * { assetKey, hasFile, options: [{ label, value }] }.
     */
    @AuraEnabled
    public static Map<String, Object> getDraftWatermarkSetting() {
        String key = settingKey();
        DocGenFlsGuard.assertAccessible(
            DocGen_Asset__c.sObjectType,
            new Set<String>{ 'Name', 'Asset_Key__c', 'Asset_Type__c', 'Is_Active__c' }
        );
        List<Map<String, String>> options = new List<Map<String, String>>();
        /* code-analyzer-suppress ApexFlsViolation */
        for (DocGen_Asset__c a : [
            SELECT Name, Asset_Key__c
            FROM DocGen_Asset__c
            WHERE Is_Active__c = TRUE AND (Asset_Type__c = 'Image' OR Asset_Type__c = NULL)
            WITH SYSTEM_MODE
            ORDER BY Name ASC
            LIMIT 500
        ]) {
            options.add(
                new Map<String, String>{ 'label' => a.Name + ' (' + a.Asset_Key__c + ')', 'value' => a.Asset_Key__c }
            );
        }
        return new Map<String, Object>{
            'assetKey' => key,
            'hasFile' => String.isNotBlank(key) && watermarkCvId() != null,
            'options' => options
        };
    }

    /** Saves the draft watermark asset key. Blank turns drafts off. */
    @AuraEnabled
    public static void saveDraftWatermarkAssetKey(String assetKey) {
        if (
            !FeatureManagement.checkPermission('DocGen_Admin_Access') &&
            !Schema.sObjectType.DocGen_Settings__c.isUpdateable()
        ) {
            throw DocGenService.ahe('Insufficient privileges to modify DocGen settings.');
        }
        String value = String.isBlank(assetKey) ? null : assetKey.trim();
        if (value != null && DocGenService.resolveAssetCvIds(new Set<String>{ value }).get(value) == null) {
            throw DocGenService.ahe(
                'No active image asset with the key "' + value + '" has a file. Upload the image in Assets first.'
            );
        }
        DocGen_Settings__c settings = DocGen_Settings__c.getOrgDefaults();
        settings.Draft_Watermark_Asset_Key__c = value;
        Set<String> fields = new Set<String>{ 'Draft_Watermark_Asset_Key__c' };
        DocGenFlsGuard.assertCreateable(settings, fields);
        DocGenFlsGuard.assertUpdateable(settings, fields);
        try {
            /* code-analyzer-suppress ApexFlsViolation */
            Database.upsert(settings, AccessLevel.SYSTEM_MODE);
        } catch (DmlException e) {
            throw DocGenService.dmlAhe(e, DocGen_Settings__c.sObjectType);
        }
    }
}
