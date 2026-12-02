// Modified by Dura Composites Ltd.
/**
 * Sends DocGen signature-flow emails. As of #193 all message rendering is
 * delegated to DocGenEmailTemplateService (record-driven, admin-brandable,
 * built-in-default fallback). This class keeps the send-side concerns:
 * recipient/OWA/reply-to wiring, sequential-signing logic, delivery-status
 * write-back, and best-effort error logging.
 */
// "without sharing" + guest FLS-guard variants are load-bearing: the guided
// drawn-signature path finishes inside the GUEST signer's transaction
// (saveCompositedSignedPdf), and every read here is an internal, requestId-scoped
// config lookup — the guest has no sharing on DocGen_Signature_Request__c, so a
// "with sharing" SYSTEM_MODE query returns no rows and the completion emails
// silently fail (logged as "List has no rows" / "Insufficient FLS ...Template__c").
// Same security model as DocGenSignatureController (also without sharing): the
// capability is the validated signing token upstream, not record sharing.
public without sharing class DocGenSignatureEmailService {
    /**
     * Dura — test seam. When a test sets this to a list, the request/reminder,
     * completion and sender-notification paths add their messages here instead
     * of sending them, so tests can read Reply-To, subject and body (scratch and
     * packaging orgs have no Org-Wide Email Address to send from).
     */
    @TestVisible
    private static List<Messaging.SingleEmailMessage> capturedForTest;

    /**
     * Data wrapper for each signer email to send.
     */
    public class SignerEmail {
        public String signerName;
        public String signerEmail;
        public String roleName;
        public String signatureUrl;
        public Id contactId;
        // Dura #25 — a copy recipient (for information only): sets IsCopy, not IsSigner.
        public Boolean isCopy = false;

        public SignerEmail(String signerName, String signerEmail, String roleName, String signatureUrl, Id contactId) {
            this.signerName = signerName;
            this.signerEmail = signerEmail;
            this.roleName = roleName;
            this.signatureUrl = signatureUrl;
            this.contactId = contactId;
        }

        /** Dura #25 — marks this recipient as a copy (true) or a signer. */
        public SignerEmail asCopy(Boolean copy) {
            this.isCopy = copy == true;
            return this;
        }
    }

    // =========================================================================
    // Signer request / reminder emails (T1 / T2)
    // =========================================================================

    public static void sendSignatureRequestEmails(List<SignerEmail> signers, String documentTitle) {
        sendSignatureRequestEmails(signers, documentTitle, null, null);
    }

    public static void sendSignatureRequestEmails(List<SignerEmail> signers, String documentTitle, Id requestId) {
        sendSignatureRequestEmails(signers, documentTitle, requestId, null);
    }

    /**
     * Sends signature request emails. messageOverride (optional) replaces the
     * {Message} token for this send only — the send-time custom message — and
     * never touches the branded chrome or the signing button.
     */
    public static void sendSignatureRequestEmails(
        List<SignerEmail> signers,
        String documentTitle,
        Id requestId,
        String messageOverride
    ) {
        sendSignatureRequestEmails(signers, documentTitle, requestId, messageOverride, null);
    }

    /**
     * Adds an optional per-send subjectOverride (merge-token aware) on top of the
     * messageOverride — the send-time "subject + message" customization.
     */
    public static void sendSignatureRequestEmails(
        List<SignerEmail> signers,
        String documentTitle,
        Id requestId,
        String messageOverride,
        String subjectOverride
    ) {
        sendRequestLikeEmails(
            signers,
            documentTitle,
            requestId,
            messageOverride,
            DocGenEmailTemplateService.TYPE_REQUEST,
            subjectOverride
        );
    }

    /** Reminder variant — same recipients/branding, the reminder template. */
    public static void sendSignatureReminderEmails(List<SignerEmail> signers, String documentTitle, Id requestId) {
        sendRequestLikeEmails(signers, documentTitle, requestId, null, DocGenEmailTemplateService.TYPE_REMINDER, null);
    }

    /**
     * #208 — the request's document template's Default_Email_Message__c, or null.
     * FLS-guard + SYSTEM_MODE (internal config read; USER_MODE on a new packaged
     * field breaks the namespaced build and guest senders lack template read).
     */
    @TestVisible
    private static String templateDefaultMessage(Id requestId) {
        if (requestId == null) {
            return null;
        }
        DocGenFlsGuard.guestAssertAccessible(DocGen_Signature_Request__c.sObjectType, new Set<String>{ 'Template__c' });
        DocGenFlsGuard.guestAssertAccessible(
            DocGen_Template__c.sObjectType,
            new Set<String>{ 'Default_Email_Message__c' }
        );
        /* code-analyzer-suppress ApexFlsViolation */
        List<DocGen_Signature_Request__c> reqs = [
            SELECT Template__c, Template__r.Default_Email_Message__c
            FROM DocGen_Signature_Request__c
            WHERE Id = :requestId
            WITH SYSTEM_MODE
            LIMIT 1
        ];
        if (reqs.isEmpty() || reqs[0].Template__c == null) {
            return null;
        }
        return reqs[0].Template__r.Default_Email_Message__c;
    }

    /**
     * The request fields the request/reminder tokens and flags need: stamped
     * Expires_At__c (null on legacy requests), CreatedDate (the legacy expiry
     * base) and the resolved Require_Email_Verification__c. null when there is
     * no requestId. FLS-guard + SYSTEM_MODE (internal config read; USER_MODE on a
     * new packaged field breaks the namespaced build and guest senders lack
     * request read).
     */
    private static DocGen_Signature_Request__c requestContext(Id requestId) {
        if (requestId == null) {
            return null;
        }
        DocGenFlsGuard.guestAssertAccessible(
            DocGen_Signature_Request__c.sObjectType,
            new Set<String>{ 'Expires_At__c', 'Require_Email_Verification__c' }
        );
        /* code-analyzer-suppress ApexFlsViolation */
        List<DocGen_Signature_Request__c> reqs = [
            SELECT Expires_At__c, CreatedDate, Require_Email_Verification__c
            FROM DocGen_Signature_Request__c
            WHERE Id = :requestId
            WITH SYSTEM_MODE
            LIMIT 1
        ];
        return reqs.isEmpty() ? null : reqs[0];
    }

    // Internal previews never deliver invitations, reminders, or completion notices.
    private static Boolean isInternalPreview(Id requestId) {
        if (requestId == null)
            return false;
        DocGenFlsGuard.guestAssertAccessible(
            DocGen_Signature_Request__c.sObjectType,
            new Set<String>{ 'PDF_Internal_Preview__c' }
        );
        List<DocGen_Signature_Request__c> rows = [
            SELECT PDF_Internal_Preview__c
            FROM DocGen_Signature_Request__c
            WHERE Id = :requestId
            WITH SYSTEM_MODE
            LIMIT 1
        ];
        return !rows.isEmpty() && rows[0].PDF_Internal_Preview__c == true;
    }

    private static void sendRequestLikeEmails(
        List<SignerEmail> signers,
        String documentTitle,
        Id requestId,
        String messageOverride,
        String templateType,
        String subjectOverride
    ) {
        if (signers == null || signers.isEmpty() || isInternalPreview(requestId)) {
            return;
        }

        DocGen_Settings__c settings = DocGen_Settings__c.getOrgDefaults();
        // #369 — the request's template's Brand, if any, supplies its own OWA
        // ahead of the org default; getBrand() already excludes inactive brands.
        Id brandId = DocGenBrandResolver.resolveBrandForRequest(requestId);
        DocGen_Brand__c activeBrand = DocGenBrandResolver.getBrand(brandId);
        String owaId = (activeBrand != null && String.isNotBlank(activeBrand.OWA_Id__c))
            ? activeBrand.OWA_Id__c
            : (settings == null ? null : settings.Signature_OWA_Id__c);
        // Dura: with a Microsoft 365 Named Credential set, these go out from the request
        // creator's own mailbox through Graph (DocGenGraphMail) and need no OWA.
        Boolean viaGraph = DocGenGraphMail.isEnabled();
        // OWA is required for signature emails — guest users cannot send without one,
        // and consistent branding requires all emails come from the same address.
        if (!viaGraph && String.isBlank(owaId)) {
            String errMsg = 'Emails not sent — no Org-Wide Email Address configured. Set one in DocGen > Signatures settings.';
            System.debug(LoggingLevel.ERROR, 'DocGen: ' + errMsg);
            updateEmailStatus(requestId, errMsg);
            return;
        }

        // Sender identity for the {SenderName} token and Reply-To. Resolve from the
        // request CREATOR, not UserInfo — this method also runs from
        // DocGenSignaturePdfTrigger as the Automated Process user (sequential signing,
        // #379), whose non-routable noreply@<orgId> address makes Messaging.sendEmail
        // reject the whole message on Reply-To. The running user is only the fallback
        // when there is no request context (or the creator has no email).
        String senderName = UserInfo.getName();
        String senderEmail = UserInfo.getUserEmail();
        if (requestId != null) {
            try {
                DocGenFlsGuard.guestAssertAccessible(
                    DocGen_Signature_Request__c.sObjectType,
                    new Set<String>{ 'CreatedById' }
                );
                /* code-analyzer-suppress ApexFlsViolation, DatabaseOperationsMustUseWithSharing */
                DocGen_Signature_Request__c creatorRow = [
                    SELECT CreatedById
                    FROM DocGen_Signature_Request__c
                    WHERE Id = :requestId
                    WITH SYSTEM_MODE
                    LIMIT 1
                ]; // NOPMD
                DocGenFlsGuard.guestAssertAccessible(User.sObjectType, new Set<String>{ 'Name', 'Email' });
                /* code-analyzer-suppress ApexFlsViolation, DatabaseOperationsMustUseWithSharing */
                User creator = [
                    SELECT Name, Email
                    FROM User
                    WHERE Id = :creatorRow.CreatedById
                    WITH SYSTEM_MODE
                    LIMIT 1
                ]; // NOPMD
                if (String.isNotBlank(creator.Email)) {
                    senderName = creator.Name;
                    senderEmail = creator.Email;
                }
            } catch (Exception resolveEx) {
                System.debug(
                    LoggingLevel.WARN,
                    'DocGen: could not resolve request creator for Reply-To: ' + resolveEx.getMessage()
                );
            }
        }
        // {ExpirationHours} reflects the request's actual signing window (stamped
        // Expires_At__c, or the legacy 48h when no requestId / no stamp).
        DocGen_Signature_Request__c ctx = requestContext(requestId);
        Datetime expiresAt = ctx == null ? null : ctx.Expires_At__c;
        String expirationHours = String.valueOf(DocGenSignatureExpiry.effectiveHours(expiresAt));
        // Dura #23 — the same moment as a date, in the org's time zone.
        Datetime effectiveExpiry = DocGenSignatureExpiry.effectiveExpiry(
            expiresAt,
            ctx == null ? null : ctx.CreatedDate
        );
        String expirationDate = DocGenSignatureExpiry.formatDate(effectiveExpiry);
        String expirationDateTime = DocGenSignatureExpiry.formatDateTime(effectiveExpiry);
        // Dura #24 — the same rule the signing page uses: blank means required.
        Boolean requiresVerification = ctx == null || ctx.Require_Email_Verification__c != false;

        String defaultMessage = DocGenEmailTemplateService.defaultMessage(templateType);
        // Dura #24 — HasMessage: the sender typed a message, or a configured
        // default applies (the template's Default Email Message or the org's
        // Signature Email Message). The package's own generic line does not count.
        Boolean hasMessage = String.isNotBlank(messageOverride);
        DocGen_Settings__c msgSettings = DocGen_Settings__c.getOrgDefaults();
        if (msgSettings != null && String.isNotBlank(msgSettings.Signature_Email_Message__c)) {
            hasMessage = true;
        }
        // #208 — when the sender supplied no message, a Default_Email_Message__c on
        // the request's document template beats the generic type default. A send-time
        // override (handled inside render) still wins over both.
        if (String.isBlank(messageOverride)) {
            String tplDefault = templateDefaultMessage(requestId);
            if (String.isNotBlank(tplDefault)) {
                defaultMessage = tplDefault;
                hasMessage = true;
            }
        }

        List<Messaging.SingleEmailMessage> emails = new List<Messaging.SingleEmailMessage>();
        List<DocGenGraphMail.Message> graphMessages = new List<DocGenGraphMail.Message>();
        for (SignerEmail signer : signers) {
            Map<String, String> tokens = new Map<String, String>{
                'SignerName' => signer.signerName,
                'SignerEmail' => signer.signerEmail,
                'RoleName' => signer.roleName,
                'DocumentTitle' => documentTitle,
                'SenderName' => senderName,
                'SignatureUrl' => signer.signatureUrl,
                'ExpirationHours' => expirationHours,
                'ExpirationDate' => expirationDate,
                'ExpirationDateTime' => expirationDateTime,
                'Message' => defaultMessage
            };
            DocGenEmailTemplateService.putFlag(
                tokens,
                DocGenEmailTemplateService.FLAG_REQUIRES_VERIFICATION,
                requiresVerification
            );
            DocGenEmailTemplateService.putFlag(tokens, DocGenEmailTemplateService.FLAG_HAS_MESSAGE, hasMessage);
            // Dura #25 — IsSigner / IsCopy for this recipient.
            DocGenEmailTemplateService.putRecipientFlags(tokens, signer.isCopy);
            DocGenEmailTemplateService.RenderedEmail rendered = DocGenEmailTemplateService.render(
                templateType,
                tokens,
                messageOverride,
                brandId
            );

            String subject = String.isNotBlank(subjectOverride)
                ? DocGenEmailTemplateService.renderSubject(subjectOverride, tokens)
                : rendered.subject;

            if (viaGraph) {
                graphMessages.add(
                    new DocGenGraphMail.Message(signer.signerEmail, signer.signerName, subject, rendered.htmlBody)
                );
                continue;
            }

            Messaging.SingleEmailMessage email = new Messaging.SingleEmailMessage();
            email.setSubject(subject);
            email.setHtmlBody(rendered.htmlBody);
            if (String.isNotBlank(rendered.plainBody)) {
                email.setPlainTextBody(rendered.plainBody);
            }
            email.setSaveAsActivity(false);
            email.setOrgWideEmailAddressId(owaId);

            // Reply-to the creating user so signer replies reach a human, not the OWA.
            // Never set a non-routable noreply@<orgId> address (the Automated Process
            // user's, when this runs from the platform-event trigger) — Messaging.sendEmail
            // rejects the whole message with INVALID_EMAIL_ADDRESS (#379).
            if (String.isNotBlank(senderEmail) && !senderEmail.startsWithIgnoreCase('noreply@')) {
                email.setReplyTo(senderEmail);
            }

            // Use Contact as recipient if available (enables activity tracking).
            if (signer.contactId != null) {
                email.setTargetObjectId(signer.contactId);
                email.setTreatTargetObjectAsRecipient(true);
            } else {
                email.setToAddresses(new List<String>{ signer.signerEmail });
            }

            emails.add(email);
        }

        if (viaGraph) {
            DocGenGraphMail.send(requestId, graphMessages, templateType);
            return;
        }

        if (capturedForTest != null) {
            capturedForTest.addAll(emails);
            return;
        }
        if (!emails.isEmpty()) {
            List<Messaging.SendEmailResult> results = Messaging.sendEmail(emails, false);
            List<String> statusParts = new List<String>();
            Boolean anyFailed = false;
            for (Integer i = 0; i < results.size(); i++) {
                if (results[i].isSuccess()) {
                    statusParts.add(signers[i].signerEmail + ': Sent');
                } else {
                    anyFailed = true;
                    for (Messaging.SendEmailError err : results[i].getErrors()) {
                        String errDetail = err.getMessage() + ' (code: ' + err.getStatusCode() + ')';
                        statusParts.add(signers[i].signerEmail + ': FAILED — ' + errDetail);
                        System.debug(
                            LoggingLevel.ERROR,
                            'DocGen: Signature email failed for ' + signers[i].signerEmail + ': ' + errDetail
                        );
                    }
                }
            }
            String statusMsg = String.join(statusParts, '\n');
            if (anyFailed) {
                statusMsg =
                    'EMAIL DELIVERY ERRORS\n' +
                    statusMsg +
                    '\n\nCheck: (1) Org-Wide Email Address is set to "All Profiles" (2) Email Deliverability is "All Email" (3) Daily email limit not exceeded';
            }
            updateEmailStatus(requestId, statusMsg);
        }
    }

    // =========================================================================
    // Sender Notifications (T4 / T5 / T6)
    // =========================================================================

    /** Notifies the sender that a signer has completed their signature. */
    public static void sendSignerCompletedNotification(Id requestId, DocGen_Signer__c signer) {
        sendSenderNotification(
            requestId,
            DocGenEmailTemplateService.TYPE_SIGNER_COMPLETED,
            new Map<String, String>{
                'SignerName' => signer.Signer_Name__c,
                'RoleName' => signer.Role_Name__c,
                'RequestId' => String.valueOf(requestId)
            }
        );
    }

    /** Notifies the sender that all signers have completed. */
    public static void sendAllSignedNotification(Id requestId) {
        sendAllSignedNotification(requestId, null, null);
    }

    /**
     * All-signed sender notification with the finalized PDF attached. signedPdf
     * null (or over the attachment cap) sends the plain notification.
     */
    public static void sendAllSignedNotification(Id requestId, Blob signedPdf, String fileName) {
        sendSenderNotification(
            requestId,
            DocGenEmailTemplateService.TYPE_ALL_SIGNED,
            new Map<String, String>{
                'RequestId' => String.valueOf(requestId),
                'Message' => completionMessage(requestId)
            },
            buildPdfAttachment(signedPdf, fileName)
        );
    }

    // #412 M2 — whether a request whose approvals may carry markups was approved with comments,
    // and on which documents. Blank for everything else.
    @TestVisible
    private static String completionMessage(Id requestId) {
        try {
            return DocGenSignatureAttachments.approvalSummary(requestId);
        } catch (Exception e) {
            System.debug(LoggingLevel.WARN, 'DocGen: completion approval summary failed: ' + e.getMessage());
            return '';
        }
    }

    /** Notifies every signer who had not signed when the request was revoked. */
    public static void sendSignerRevokedEmails(Id requestId) {
        if (isInternalPreview(requestId)) {
            return;
        }
        try {
            DocGenFlsGuard.guestAssertAccessible(
                DocGen_Signature_Request__c.sObjectType,
                new Set<String>{ 'Template__c', 'Source_Document_Id__c', 'CreatedById' }
            );
            DocGenFlsGuard.guestAssertAccessible(
                DocGen_Signer__c.sObjectType,
                new Set<String>{
                    'Signer_Name__c',
                    'Signer_Email__c',
                    'Role_Name__c',
                    'Status__c',
                    'Signature_Request__c',
                    'Recipient_Type__c',
                    'Copy_When__c'
                }
            );
            /* code-analyzer-suppress ApexFlsViolation, DatabaseOperationsMustUseWithSharing */
            DocGen_Signature_Request__c req = [
                SELECT
                    Id,
                    Template__r.Name,
                    Source_Document_Id__c,
                    CreatedById,
                    (
                        SELECT Signer_Name__c, Signer_Email__c, Role_Name__c, Recipient_Type__c, Copy_When__c
                        FROM Signers__r
                        WHERE Status__c != 'Signed'
                    )
                FROM DocGen_Signature_Request__c
                WHERE Id = :requestId
                WITH SYSTEM_MODE
                LIMIT 1
            ];
            if (req.Signers__r == null || req.Signers__r.isEmpty()) {
                return;
            }

            DocGen_Settings__c settings = DocGen_Settings__c.getOrgDefaults();
            Id brandId = DocGenBrandResolver.resolveBrandForRequest(requestId);
            DocGen_Brand__c activeBrand = DocGenBrandResolver.getBrand(brandId);
            String owaId = (activeBrand != null && String.isNotBlank(activeBrand.OWA_Id__c))
                ? activeBrand.OWA_Id__c
                : (settings == null ? null : settings.Signature_OWA_Id__c);
            Boolean viaGraph = DocGenGraphMail.isEnabled();
            if (!viaGraph && String.isBlank(owaId)) {
                updateEmailStatus(requestId, 'Revocation emails not sent — no Org-Wide Email Address configured.');
                return;
            }

            String senderName = UserInfo.getName();
            String senderEmail = UserInfo.getUserEmail();
            DocGenFlsGuard.guestAssertAccessible(User.sObjectType, new Set<String>{ 'Name', 'Email' });
            /* code-analyzer-suppress ApexFlsViolation, DatabaseOperationsMustUseWithSharing */
            User creator = [SELECT Name, Email FROM User WHERE Id = :req.CreatedById WITH SYSTEM_MODE LIMIT 1];
            if (String.isNotBlank(creator.Name))
                senderName = creator.Name;
            if (String.isNotBlank(creator.Email))
                senderEmail = creator.Email;

            // Dura: the document's own title (Document Title Format), not the template name.
            String documentTitle = DocGenSignatureService.documentTitleFor(req.Id);

            List<Messaging.SingleEmailMessage> emails = new List<Messaging.SingleEmailMessage>();
            List<DocGenGraphMail.Message> graphMessages = new List<DocGenGraphMail.Message>();
            for (DocGen_Signer__c signer : req.Signers__r) {
                if (String.isBlank(signer.Signer_Email__c))
                    continue;
                // Dura #25 — a copy told only on completion never knew about the request.
                if (DocGenRecipientTypes.isCompletionOnlyCopy(signer))
                    continue;
                Map<String, String> revokedTokens = new Map<String, String>{
                    'SignerName' => signer.Signer_Name__c,
                    'SenderName' => senderName,
                    'DocumentTitle' => documentTitle,
                    'RoleName' => signer.Role_Name__c,
                    'RequestId' => String.valueOf(requestId),
                    'Message' => 'This signature request has been revoked. No further action is required.'
                };
                DocGenEmailTemplateService.putRecipientFlags(revokedTokens, DocGenRecipientTypes.isCopy(signer));
                DocGenEmailTemplateService.RenderedEmail rendered = DocGenEmailTemplateService.render(
                    DocGenEmailTemplateService.TYPE_REVOKED,
                    revokedTokens,
                    null,
                    brandId
                );
                if (viaGraph) {
                    graphMessages.add(
                        new DocGenGraphMail.Message(
                            signer.Signer_Email__c,
                            signer.Signer_Name__c,
                            rendered.subject,
                            rendered.htmlBody
                        )
                    );
                    continue;
                }
                Messaging.SingleEmailMessage email = new Messaging.SingleEmailMessage();
                email.setToAddresses(new List<String>{ signer.Signer_Email__c });
                email.setSubject(rendered.subject);
                email.setHtmlBody(rendered.htmlBody);
                if (String.isNotBlank(rendered.plainBody))
                    email.setPlainTextBody(rendered.plainBody);
                email.setSaveAsActivity(false);
                email.setOrgWideEmailAddressId(owaId);
                if (String.isNotBlank(senderEmail) && !senderEmail.startsWithIgnoreCase('noreply@')) {
                    email.setReplyTo(senderEmail);
                }
                emails.add(email);
            }
            if (viaGraph) {
                DocGenGraphMail.send(requestId, graphMessages, DocGenEmailTemplateService.TYPE_REVOKED);
            } else if (capturedForTest != null) {
                capturedForTest.addAll(emails);
            } else if (!emails.isEmpty()) {
                Messaging.sendEmail(emails, false);
            }
        } catch (Exception e) {
            System.debug(LoggingLevel.WARN, 'DocGen: signer revocation emails failed: ' + e.getMessage());
            logSignatureEmailFailure('sendSignerRevokedEmails', requestId, e);
        }
    }
    /** Notifies the sender that a signer has declined. */
    public static void sendDeclineNotification(Id requestId, DocGen_Signer__c signer, String reason) {
        sendSenderNotification(
            requestId,
            DocGenEmailTemplateService.TYPE_DECLINED,
            new Map<String, String>{
                'SignerName' => signer.Signer_Name__c,
                'RoleName' => signer.Role_Name__c,
                'RequestId' => String.valueOf(requestId),
                'Message' => declineMessage(requestId, signer.Id, reason)
            }
        );
    }

    // The signer's reason, then (#412) what the decline covered: which attached documents they
    // opened and marked up, so the sender knows whether the comments cover the whole set.
    @TestVisible
    private static String declineMessage(Id requestId, Id signerId, String reason) {
        List<String> parts = new List<String>();
        if (String.isNotBlank(reason)) {
            parts.add('Reason: ' + reason);
        }
        try {
            String summary = DocGenSignatureAttachments.reviewSummary(requestId, signerId);
            if (String.isNotBlank(summary)) {
                parts.add(summary);
            }
        } catch (Exception e) {
            System.debug(LoggingLevel.WARN, 'DocGen: decline review summary failed: ' + e.getMessage());
        }
        return String.join(parts, '\n\n');
    }

    /**
     * Sends a notification email to the user who created the signature request,
     * rendered from the template for the given type.
     */
    private static void sendSenderNotification(Id requestId, String templateType, Map<String, String> tokens) {
        sendSenderNotification(requestId, templateType, tokens, null);
    }

    private static void sendSenderNotification(
        Id requestId,
        String templateType,
        Map<String, String> tokens,
        Messaging.EmailFileAttachment attachment
    ) {
        if (isInternalPreview(requestId))
            return;
        try {
            DocGenFlsGuard.guestAssertAccessible(
                DocGen_Signature_Request__c.sObjectType,
                new Set<String>{ 'CreatedById', 'Related_Record_Id__c' }
            );
            /* code-analyzer-suppress ApexFlsViolation, DatabaseOperationsMustUseWithSharing */
            DocGen_Signature_Request__c req = [
                SELECT CreatedById, Related_Record_Id__c
                FROM DocGen_Signature_Request__c
                WHERE Id = :requestId
                WITH SYSTEM_MODE
                LIMIT 1
            ]; // NOPMD

            // Dura #27 — clickable links for the sender, beside the raw {RequestId}.
            tokens = tokens == null ? new Map<String, String>() : tokens.clone();
            if (!tokens.containsKey('RecordUrl')) {
                tokens.put('RecordUrl', recordUrl(req.Related_Record_Id__c));
            }
            if (!tokens.containsKey('RequestUrl')) {
                tokens.put('RequestUrl', recordUrl(requestId));
            }

            DocGenFlsGuard.guestAssertAccessible(User.sObjectType, new Set<String>{ 'Email' });
            /* code-analyzer-suppress ApexFlsViolation, DatabaseOperationsMustUseWithSharing */
            User sender = [SELECT Email FROM User WHERE Id = :req.CreatedById WITH SYSTEM_MODE LIMIT 1]; // NOPMD
            if (String.isBlank(sender.Email)) {
                return;
            }

            // #369 — the request's template's Brand, if any, supplies its own
            // identity/OWA ahead of the org default.
            Id brandId = DocGenBrandResolver.resolveBrandForRequest(requestId);
            DocGen_Brand__c activeBrand = DocGenBrandResolver.getBrand(brandId);
            DocGenEmailTemplateService.RenderedEmail rendered = DocGenEmailTemplateService.render(
                templateType,
                tokens,
                null,
                brandId
            );

            Messaging.SingleEmailMessage email = new Messaging.SingleEmailMessage();
            email.setToAddresses(new List<String>{ sender.Email });
            email.setSubject(rendered.subject);
            email.setHtmlBody(rendered.htmlBody);
            if (String.isNotBlank(rendered.plainBody)) {
                email.setPlainTextBody(rendered.plainBody);
            }
            email.setSaveAsActivity(false);
            if (attachment != null) {
                email.setFileAttachments(new List<Messaging.EmailFileAttachment>{ attachment });
            }

            DocGen_Settings__c settings = DocGen_Settings__c.getOrgDefaults();
            String owaId = (activeBrand != null && String.isNotBlank(activeBrand.OWA_Id__c))
                ? activeBrand.OWA_Id__c
                : (settings == null ? null : settings.Signature_OWA_Id__c);
            if (String.isNotBlank(owaId)) {
                email.setOrgWideEmailAddressId(owaId);
            }

            if (capturedForTest != null) {
                capturedForTest.add(email);
                return;
            }
            Messaging.sendEmail(new List<Messaging.SingleEmailMessage>{ email }, false);
        } catch (Exception e) {
            System.debug(LoggingLevel.WARN, 'DocGen: Sender notification failed: ' + e.getMessage());
            logSignatureEmailFailure('sendSenderNotification', requestId, e);
        }
    }

    // =========================================================================
    // Signer completion confirmation (T7)
    // =========================================================================

    /**
     * Sends a completion confirmation to the SIGNERS themselves once everyone has
     * signed. Branded like the request email. Best-effort: a missing OWA or a send
     * error is surfaced to Email_Status__c / the error log, never thrown, so it
     * can't block the finalize that calls it.
     */
    public static void sendSignerCompletionEmails(Id requestId) {
        sendSignerCompletionEmails(requestId, null, null);
    }

    /**
     * Completion confirmation with the finalized PDF attached. One attachment
     * instance is reused across every signer's message (the Blob rides along by
     * reference — no per-recipient heap copies). signedPdf null (or over the
     * attachment cap) sends the plain confirmation.
     */
    public static void sendSignerCompletionEmails(Id requestId, Blob signedPdf, String fileName) {
        if (isInternalPreview(requestId))
            return;
        Messaging.EmailFileAttachment attachment = buildPdfAttachment(signedPdf, fileName);
        try {
            DocGenFlsGuard.guestAssertAccessible(
                DocGen_Signature_Request__c.sObjectType,
                new Set<String>{ 'Template__c', 'CreatedById' }
            );
            // Dura #25 — signers who signed, and every copy (on send or on completion).
            DocGenFlsGuard.guestAssertAccessible(
                DocGen_Signer__c.sObjectType,
                new Set<String>{ 'Signer_Name__c', 'Signer_Email__c', 'Recipient_Type__c', 'Status__c' }
            );
            /* code-analyzer-suppress ApexFlsViolation, DatabaseOperationsMustUseWithSharing */
            DocGen_Signature_Request__c req = [
                SELECT
                    Template__c,
                    CreatedById,
                    (
                        SELECT Signer_Name__c, Signer_Email__c, Recipient_Type__c
                        FROM Signers__r
                        WHERE Status__c = 'Signed' OR Recipient_Type__c = 'Copy'
                        ORDER BY Sort_Order__c ASC
                    )
                FROM DocGen_Signature_Request__c
                WHERE Id = :requestId
                WITH SYSTEM_MODE
                LIMIT 1
            ]; // NOPMD
            if (req.Signers__r == null || req.Signers__r.isEmpty()) {
                return;
            }

            // #369 — the request's template's Brand, if any, supplies its own
            // identity/OWA ahead of the org default.
            Id brandId = DocGenBrandResolver.resolveBrandForRequest(requestId);
            DocGen_Brand__c activeBrand = DocGenBrandResolver.getBrand(brandId);
            DocGen_Settings__c settings = DocGen_Settings__c.getOrgDefaults();
            String owaId = (activeBrand != null && String.isNotBlank(activeBrand.OWA_Id__c))
                ? activeBrand.OWA_Id__c
                : (settings == null ? null : settings.Signature_OWA_Id__c);
            if (String.isBlank(owaId)) {
                // Guest/async sends require an OWA; surface the reason instead of failing silently.
                updateEmailStatus(
                    requestId,
                    'Signer completion emails not sent — no Org-Wide Email Address configured. Set one in DocGen > Signatures settings.'
                );
                return;
            }

            // Resolve a friendly document name (best-effort, guarded).
            // Dura: the document's own title (Document Title Format), not the template name.
            String docTitle = DocGenSignatureService.documentTitleFor(req.Id);

            // Dura #26 — replies reach the request creator, as on the request,
            // reminder and revoked emails, not the (often no-reply) OWA.
            String replyTo = creatorReplyTo(req.CreatedById);

            List<Messaging.SingleEmailMessage> emails = new List<Messaging.SingleEmailMessage>();
            for (DocGen_Signer__c s : req.Signers__r) {
                if (String.isBlank(s.Signer_Email__c)) {
                    continue;
                }
                Map<String, String> completionTokens = new Map<String, String>{
                    'SignerName' => s.Signer_Name__c,
                    'DocumentTitle' => docTitle
                };
                DocGenEmailTemplateService.putRecipientFlags(completionTokens, DocGenRecipientTypes.isCopy(s));
                DocGenEmailTemplateService.RenderedEmail rendered = DocGenEmailTemplateService.render(
                    DocGenEmailTemplateService.TYPE_COMPLETION,
                    completionTokens,
                    null,
                    brandId
                );
                Messaging.SingleEmailMessage email = new Messaging.SingleEmailMessage();
                email.setToAddresses(new List<String>{ s.Signer_Email__c });
                email.setSubject(rendered.subject);
                email.setHtmlBody(rendered.htmlBody);
                if (String.isNotBlank(rendered.plainBody)) {
                    email.setPlainTextBody(rendered.plainBody);
                }
                email.setSaveAsActivity(false);
                email.setOrgWideEmailAddressId(owaId);
                if (replyTo != null) {
                    email.setReplyTo(replyTo);
                }
                if (attachment != null) {
                    email.setFileAttachments(new List<Messaging.EmailFileAttachment>{ attachment });
                }
                emails.add(email);
            }
            if (capturedForTest != null) {
                capturedForTest.addAll(emails);
                return;
            }
            if (!emails.isEmpty()) {
                Messaging.sendEmail(emails, false);
            }
        } catch (Exception e) {
            System.debug(LoggingLevel.WARN, 'DocGen: Signer completion emails failed: ' + e.getMessage());
            logSignatureEmailFailure('sendSignerCompletionEmails', requestId, e);
        }
    }

    /**
     * Shared PDF attachment for completion emails. Returns null when there is no
     * PDF or it exceeds the email attachment cap (the notification still goes out
     * plain — the signed document is always on the related record regardless).
     */
    private static final Integer MAX_ATTACHMENT_BYTES = 20 * 1024 * 1024;

    private static Messaging.EmailFileAttachment buildPdfAttachment(Blob pdf, String fileName) {
        if (pdf == null) {
            return null;
        }
        if (pdf.size() > MAX_ATTACHMENT_BYTES) {
            System.debug(
                LoggingLevel.WARN,
                'DocGen: signed PDF (' + pdf.size() + ' bytes) exceeds the email attachment cap — sending without it.'
            );
            return null;
        }
        Messaging.EmailFileAttachment att = new Messaging.EmailFileAttachment();
        String name = String.isNotBlank(fileName) ? fileName : 'Signed Document';
        att.setFileName(name.endsWith('.pdf') ? name : name + '.pdf');
        att.setContentType('application/pdf');
        att.setBody(pdf);
        return att;
    }

    // =========================================================================
    // Shared helpers
    // =========================================================================

    /**
     * Dura #26 — the request creator's email for Reply-To, or null when there is
     * none or it is a non-routable noreply@ address (the Automated Process user's;
     * Messaging.sendEmail rejects the whole message on it, #379). Best-effort.
     */
    @TestVisible
    private static String creatorReplyTo(Id creatorId) {
        if (creatorId == null) {
            return null;
        }
        try {
            DocGenFlsGuard.guestAssertAccessible(User.sObjectType, new Set<String>{ 'Email' });
            /* code-analyzer-suppress ApexFlsViolation, DatabaseOperationsMustUseWithSharing */
            List<User> users = [SELECT Email FROM User WHERE Id = :creatorId WITH SYSTEM_MODE LIMIT 1]; // NOPMD
            String email = users.isEmpty() ? null : users[0].Email;
            if (String.isBlank(email) || email.startsWithIgnoreCase('noreply@')) {
                return null;
            }
            return email;
        } catch (Exception e) {
            System.debug(
                LoggingLevel.WARN,
                'DocGen: could not resolve request creator for Reply-To: ' + e.getMessage()
            );
            return null;
        }
    }

    /**
     * Dura #27 — a Lightning record link for an Id string, built from the org's
     * My Domain URL (the same in guest and Automated Process contexts). Blank for
     * a blank or malformed Id, so a template never shows a broken link.
     */
    @TestVisible
    private static String recordUrl(String recordId) {
        if (String.isBlank(recordId)) {
            return '';
        }
        Id parsed;
        try {
            parsed = Id.valueOf(recordId.trim());
        } catch (Exception e) {
            return '';
        }
        String base = URL.getOrgDomainUrl().toExternalForm();
        Schema.SObjectType objType = parsed.getSObjectType();
        if (objType == null) {
            return base + '/' + parsed;
        }
        return base + '/lightning/r/' + objType.getDescribe().getName() + '/' + parsed + '/view';
    }

    /**
     * Records a swallowed signature-email failure to DocGen_Error_Log__c so admins can
     * see it on the Error Log tab instead of only in a debug log. Best-effort.
     */
    private static void logSignatureEmailFailure(String operation, Id requestId, Exception cause) {
        DocGenErrorLogger.Entry entry = new DocGenErrorLogger.Entry();
        entry.severity = 'Warning';
        entry.context = 'Signature Email';
        entry.operation = operation;
        entry.recordId = requestId == null ? null : String.valueOf(requestId);
        entry.cause = cause;
        DocGenErrorLogger.log(entry);
    }

    /**
     * Updates the Email_Status__c field on a signature request with delivery status.
     * Helps admins diagnose email delivery issues without checking debug logs.
     */
    private static void updateEmailStatus(Id requestId, String status) {
        if (requestId == null || String.isBlank(status)) {
            return;
        }
        try {
            DocGen_Signature_Request__c req = new DocGen_Signature_Request__c(Id = requestId);
            req.Email_Status__c = status.left(1000);
            // v2.0.1 — per-field FLS enforcement (Checkmarx "FLS Update").
            DocGenFlsGuard.guestAssertUpdateable(req, new Set<String>{ 'Email_Status__c' });
            /* code-analyzer-suppress ApexFlsViolation */
            Database.update(req, false, AccessLevel.SYSTEM_MODE);
        } catch (Exception e) {
            System.debug(LoggingLevel.WARN, 'DocGen: Could not update email status: ' + e.getMessage());
        }
    }
}
