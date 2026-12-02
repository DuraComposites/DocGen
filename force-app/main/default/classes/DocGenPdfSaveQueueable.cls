// Modified by Dura Composites Ltd.
/**
 * Runs DocGenService.generateDocument (full render + ContentVersion insert +
 * ContentDocumentLink) in an async Queueable so the LWC's Aura request can
 * return immediately. Big image-heavy PDFs that would otherwise trip
 * Salesforce's ~30s Aura CSRF timeout now complete without user-visible errors.
 *
 * Triggered by DocGenController.generatePdfAsync. If generation fails, the
 * exception is logged via System.debug with the record/template IDs so admins
 * can diagnose from the AsyncApexJob log.
 */
public with sharing class DocGenPdfSaveQueueable implements Queueable {
    private final Id templateId;
    private final Id recordId;
    // Dura #29: render as a watermarked draft saved as "DRAFT - <title>".
    private final Boolean isDraft;

    public DocGenPdfSaveQueueable(Id templateId, Id recordId) {
        this(templateId, recordId, false);
    }

    public DocGenPdfSaveQueueable(Id templateId, Id recordId, Boolean isDraft) {
        this.templateId = templateId;
        this.recordId = recordId;
        this.isDraft = isDraft == true;
    }

    public void execute(QueueableContext ctx) {
        try {
            if (isDraft) {
                DocGenDraftDocuments.begin(templateId, null);
            }
            DocGenService.generateDocument(templateId, recordId);
        } catch (Exception e) {
            System.debug(
                LoggingLevel.ERROR,
                'DocGenPdfSaveQueueable failed. templateId=' +
                    templateId +
                    ' recordId=' +
                    recordId +
                    ' error=' +
                    e.getMessage() +
                    ' stack=' +
                    e.getStackTraceString()
            );
            throw e;
        } finally {
            DocGenDraftDocuments.end();
        }
    }
}
