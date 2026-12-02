// Dura Composites Ltd. (new file)
/**
 * Dura #25 — recipient types on a signature request.
 *
 * A recipient (DocGen_Signer__c) is a Signer (the default; a blank Recipient_Type__c means
 * Signer, so every row written before #25 keeps working) or a Copy. A copy receives the
 * document for information only: it never signs, declines, consents or fills inputs, takes no
 * turn in sequential signing, gets no reminders and never holds up completion. Its own
 * Status__c only goes Pending to Viewed.
 *
 * Copy_When__c says when a copy hears about the request:
 *   On_Send        the request email at send time with a view-only link (blank means this)
 *   On_Completion  nothing until everyone has signed: no email, link, token or page; then the
 *                  Completion Confirmation with the signed PDF, like every other copy
 *
 * Every "has everyone signed?" check and every signing-turn check goes through isCopy, so the
 * rule lives in one place.
 */
public with sharing class DocGenRecipientTypes {
    public static final String TYPE_SIGNER = 'Signer';
    public static final String TYPE_COPY = 'Copy';
    public static final String WHEN_ON_SEND = 'On_Send';
    public static final String WHEN_ON_COMPLETION = 'On_Completion';

    /** The banner on the signing page and the refusal any write endpoint gives a copy. */
    public static final String COPY_NOTICE = 'You have been sent a copy for your information. No signature is needed.';

    /** True when the row is a copy recipient. Blank or anything else is a signer. */
    public static Boolean isCopy(DocGen_Signer__c recipient) {
        return recipient != null && recipient.Recipient_Type__c == TYPE_COPY;
    }

    /** True for a copy that hears nothing until the request completes. */
    public static Boolean isCompletionOnlyCopy(DocGen_Signer__c recipient) {
        return isCopy(recipient) && recipient.Copy_When__c == WHEN_ON_COMPLETION;
    }

    /**
     * Normalises a recipient type from the send screen or Flow ("Copy", "copy", "CC"...).
     * Blank is a signer. An unknown value throws rather than guess, so a typo never quietly
     * turns a signer into a copy (or the other way round).
     */
    public static String normaliseType(String raw) {
        if (String.isBlank(raw)) {
            return TYPE_SIGNER;
        }
        String v = raw.trim().toLowerCase();
        if (v == 'copy' || v == 'cc') {
            return TYPE_COPY;
        }
        if (v == 'signer' || v == 'sign' || v == 'signs') {
            return TYPE_SIGNER;
        }
        throw new DocGenException('Recipient type must be Signer or Copy. Got "' + raw + '".');
    }

    /** Normalises when a copy hears about the request. Blank means On_Send. */
    public static String normaliseWhen(String raw) {
        if (String.isBlank(raw)) {
            return WHEN_ON_SEND;
        }
        String v = raw.trim().toLowerCase().replace(' ', '_');
        if (v == 'on_send' || v == 'send' || v == 'now') {
            return WHEN_ON_SEND;
        }
        if (v == 'on_completion' || v == 'completion' || v == 'when_complete' || v == 'complete') {
            return WHEN_ON_COMPLETION;
        }
        throw new DocGenException('Copy when must be On_Send or On_Completion. Got "' + raw + '".');
    }

    /** Signers only (copies left out), in the order given. */
    public static List<DocGen_Signer__c> signersOnly(List<DocGen_Signer__c> recipients) {
        List<DocGen_Signer__c> out = new List<DocGen_Signer__c>();
        if (recipients == null) {
            return out;
        }
        for (DocGen_Signer__c r : recipients) {
            if (!isCopy(r)) {
                out.add(r);
            }
        }
        return out;
    }
}
