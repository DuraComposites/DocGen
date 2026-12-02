// Modified by Dura Composites Ltd.
/**
 * Standalone signer record for the "DocGen: Create Signature Request" Flow action.
 *
 * MUST be a top-level (standalone) class. Flow does NOT expose inner/nested Apex
 * classes as Apex-Defined variable types — @AuraEnabled on a nested class's fields
 * does nothing for the variable picker (confirmed: katiekodes.com/flow-apex-defined-data-types).
 * The original inner DocGenSignatureFlowAction.Signer therefore could never appear
 * in Flow; this standalone class replaces it for Flow authoring.
 *
 * Requirements for a managed-package Apex-Defined Flow variable, all satisfied here:
 *   - top-level (standalone) class        — Flow ignores inner classes
 *   - global class + global members       — subscriber visibility
 *   - @AuraEnabled members                — exposes the type and lets Flow set fields
 *   - explicit global no-arg constructor  — subscriber Flow must instantiate it;
 *                                           the implicit constructor is public (invisible)
 */
global class DocGenSigner {
    global DocGenSigner() {
    }

    @AuraEnabled
    global String name;

    @AuraEnabled
    global String email;

    @AuraEnabled
    global String role;

    @AuraEnabled
    global Id contactId;

    /**
     * Dura: which of the template's signer inputs this person fills, as comma-separated input
     * keys (DocGenTemplateField.key), e.g. "PO_Number,PO_File". Used only when the request sets
     * assignFieldsPerSigner; blank then means sign only.
     */
    @AuraEnabled
    global String formFieldKeys;

    /**
     * Dura #25: "Signer" (blank, the default) or "Copy". A copy receives the document for
     * information only: it never signs and never holds up completion.
     */
    @AuraEnabled
    global String recipientType;

    /**
     * Dura #25: for a copy only, when they hear about it. "On_Send" (blank, the default): the
     * request email now with a view-only link. "On_Completion": nothing until everyone has
     * signed, then the signed PDF.
     */
    @AuraEnabled
    global String copyWhen;
}
