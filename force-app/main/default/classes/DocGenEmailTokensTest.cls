// Dura Composites Ltd. — DocGen fork.
/**
 * Email tokens and conditional sections added in the Dura fork:
 *  #23 {ExpirationDate} / {ExpirationDateTime}
 *  #24 {#if Flag}...{/if} conditional sections (RequiresVerification, HasMessage)
 *  #26 Reply-To on Completion Confirmation
 *  #27 {RecordUrl} / {RequestUrl} on the sender notices
 */
@IsTest
private class DocGenEmailTokensTest {
    private static final String FAKE_OWA = '0D2000000000001AAA';

    // ---------------------------------------------------------------------
    // #24 — the conditional-section parser
    // ---------------------------------------------------------------------

    private static Map<String, String> flags(Boolean verification, Boolean message) {
        Map<String, String> v = new Map<String, String>();
        DocGenEmailTemplateService.putFlag(v, DocGenEmailTemplateService.FLAG_REQUIRES_VERIFICATION, verification);
        DocGenEmailTemplateService.putFlag(v, DocGenEmailTemplateService.FLAG_HAS_MESSAGE, message);
        return v;
    }

    @IsTest
    static void conditionals_trueAndFalseBranches() {
        String tpl = 'A{#if RequiresVerification}[code]{/if}B{#if !RequiresVerification}[nocode]{/if}C';
        Assert.areEqual('A[code]BC', DocGenEmailTemplateService.resolveConditionals(tpl, flags(true, true)));
        Assert.areEqual('AB[nocode]C', DocGenEmailTemplateService.resolveConditionals(tpl, flags(false, true)));
    }

    @IsTest
    static void conditionals_toleratesSpacesAndMultipleBlocks() {
        String tpl = '{#if  HasMessage }M{/if}|{#if ! HasMessage}none{/if}|{#if RequiresVerification}V{/if}';
        Assert.areEqual('M||V', DocGenEmailTemplateService.resolveConditionals(tpl, flags(true, true)));
        Assert.areEqual('|none|', DocGenEmailTemplateService.resolveConditionals(tpl, flags(false, false)));
    }

    @IsTest
    static void conditionals_unknownFlagIsFalse() {
        String tpl = 'x{#if IsCopy}copy{/if}{#if !IsCopy}signer{/if}y';
        Assert.areEqual('xsignery', DocGenEmailTemplateService.resolveConditionals(tpl, flags(true, true)));
    }

    @IsTest
    static void conditionals_strayAndUnterminatedSyntaxNeverLeaks() {
        // A stray close tag is dropped.
        Assert.areEqual('ab', DocGenEmailTemplateService.resolveConditionals('a{/if}b', flags(true, true)));
        // An open block with no {/if} runs to the end.
        Assert.areEqual(
            'a',
            DocGenEmailTemplateService.resolveConditionals('a{#if !HasMessage}tail', flags(true, true))
        );
        Assert.areEqual(
            'atail',
            DocGenEmailTemplateService.resolveConditionals('a{#if HasMessage}tail', flags(true, true))
        );
        // An open tag with no closing brace drops the rest.
        Assert.areEqual('a', DocGenEmailTemplateService.resolveConditionals('a{#if HasMessage', flags(true, true)));
        // Untouched when there is nothing to resolve.
        Assert.areEqual('plain {Token}', DocGenEmailTemplateService.resolveConditionals('plain {Token}', null));
        Assert.isNull(DocGenEmailTemplateService.resolveConditionals(null, null));
    }

    @IsTest
    static void conditionals_resolveInSubjectHtmlAndPlain() {
        DocGenEmailTemplateService.TemplateDef def = new DocGenEmailTemplateService.TemplateDef();
        def.type = DocGenEmailTemplateService.TYPE_REQUEST;
        def.layoutMode = DocGenEmailTemplateService.MODE_FULL_HTML;
        def.subject = '{#if RequiresVerification}Verify and sign{/if}{#if !RequiresVerification}Sign{/if}: {DocumentTitle}';
        def.bodyHtml = '<p>{#if RequiresVerification}You will get a code.{/if}{#if HasMessage}<i>{Message}</i>{/if}</p>';
        def.bodyPlain = '{#if !RequiresVerification}No code needed.{/if}';

        Map<String, String> tokens = new Map<String, String>{ 'DocumentTitle' => 'Quote 1', 'Message' => 'Hello' };
        DocGenEmailTemplateService.putFlag(tokens, DocGenEmailTemplateService.FLAG_REQUIRES_VERIFICATION, false);
        DocGenEmailTemplateService.RenderedEmail r = DocGenEmailTemplateService.renderWith(def, tokens, null);

        Assert.areEqual('Sign: Quote 1', r.subject);
        Assert.areEqual('<p><i>Hello</i></p>', r.htmlBody, 'HasMessage defaults to a non-blank {Message}');
        Assert.areEqual('No code needed.', r.plainBody);
        Assert.isFalse(r.htmlBody.contains('if:'), 'flag keys never resolve as value tokens');
    }

    @IsTest
    static void conditionals_hasMessageFalseWhenMessageBlank() {
        DocGenEmailTemplateService.TemplateDef def = new DocGenEmailTemplateService.TemplateDef();
        def.type = DocGenEmailTemplateService.TYPE_DECLINED;
        def.layoutMode = DocGenEmailTemplateService.MODE_FULL_HTML;
        def.subject = 'Declined';
        def.bodyHtml = 'start{#if HasMessage}[{Message}]{/if}end';
        DocGenEmailTemplateService.RenderedEmail r = DocGenEmailTemplateService.renderWith(
            def,
            new Map<String, String>{ 'Message' => '' },
            null
        );
        Assert.areEqual('startend', r.htmlBody);
    }

    @IsTest
    static void renderSubject_resolvesConditionals() {
        Map<String, String> tokens = new Map<String, String>{ 'DocumentTitle' => 'Quote 7', 'Message' => '' };
        DocGenEmailTemplateService.putFlag(tokens, DocGenEmailTemplateService.FLAG_REQUIRES_VERIFICATION, true);
        String out = DocGenEmailTemplateService.renderSubject(
            '{DocumentTitle}{#if RequiresVerification} (code needed){/if}{#if HasMessage} + note{/if}',
            tokens
        );
        Assert.areEqual('Quote 7 (code needed)', out);
    }

    // ---------------------------------------------------------------------
    // #23 — expiry date helpers
    // ---------------------------------------------------------------------

    @IsTest
    static void expiry_effectiveExpiryRules() {
        Datetime stamped = Datetime.newInstanceGmt(2027, 1, 1, 14, 30, 0);
        Datetime created = Datetime.newInstanceGmt(2026, 12, 1, 9, 0, 0);
        Assert.areEqual(stamped, DocGenSignatureExpiry.effectiveExpiry(stamped, created), 'stamp wins');
        Assert.areEqual(
            created.addHours(48),
            DocGenSignatureExpiry.effectiveExpiry(null, created),
            'legacy request: CreatedDate + 48 h'
        );
        Datetime noRequest = DocGenSignatureExpiry.effectiveExpiry(null, null);
        Assert.isTrue(noRequest > System.now().addHours(47), 'no request: about now + 48 h');
    }

    @IsTest
    static void expiry_formatsInOrgTimeZone() {
        DocGenSignatureExpiry.orgTimeZoneCache = 'Europe/London';
        Datetime moment = Datetime.newInstanceGmt(2027, 1, 1, 14, 30, 0);
        Assert.areEqual('Friday 1 January 2027', DocGenSignatureExpiry.formatDate(moment));
        Assert.areEqual('Friday 1 January 2027, 14:30', DocGenSignatureExpiry.formatDateTime(moment));
        // Summer time: 23:30 GMT on 30 June is 00:30 on 1 July in London.
        Datetime bst = Datetime.newInstanceGmt(2027, 6, 30, 23, 30, 0);
        Assert.areEqual('Thursday 1 July 2027', DocGenSignatureExpiry.formatDate(bst));
        Assert.areEqual('', DocGenSignatureExpiry.formatDate(null));
        Assert.areEqual('', DocGenSignatureExpiry.formatDateTime(null));
    }

    @IsTest
    static void expiry_orgTimeZoneIsRead() {
        DocGenSignatureExpiry.orgTimeZoneCache = null;
        String tz = DocGenSignatureExpiry.orgTimeZoneKey();
        Assert.areEqual([SELECT TimeZoneSidKey FROM Organization LIMIT 1].TimeZoneSidKey, tz);
    }

    // ---------------------------------------------------------------------
    // Request / reminder send: #23 tokens and #24 flags reach the email
    // ---------------------------------------------------------------------

    private static void setOwa() {
        DocGen_Settings__c st = DocGen_Settings__c.getOrgDefaults();
        st.Signature_OWA_Id__c = FAKE_OWA;
        upsert st;
    }

    private static void insertRequestTemplate() {
        insert new DocGen_Email_Template__c(
            Name = 'Token test request',
            Type__c = DocGenEmailTemplateService.TYPE_REQUEST,
            Layout_Mode__c = DocGenEmailTemplateService.MODE_FULL_HTML,
            Subject__c = '{#if RequiresVerification}[V] {/if}{DocumentTitle}',
            Body_Html__c = '<p>until {ExpirationDate} / {ExpirationDateTime} / {ExpirationHours}h</p>' +
                '{#if RequiresVerification}<p>CODE</p>{/if}{#if !RequiresVerification}<p>NOCODE</p>{/if}' +
                '{#if HasMessage}<p>MSG:{Message}</p>{/if}{#if !HasMessage}<p>NOMSG</p>{/if}',
            Is_Active__c = true
        );
        DocGenEmailTemplateService.clearCache();
    }

    private static List<DocGenSignatureEmailService.SignerEmail> oneSigner() {
        return new List<DocGenSignatureEmailService.SignerEmail>{
            new DocGenSignatureEmailService.SignerEmail('Alex', 'alex@example.com', 'Signer', 'https://x/sign', null)
        };
    }

    @IsTest
    static void requestSend_verificationOffNoMessage() {
        setOwa();
        insertRequestTemplate();
        DocGenSignatureExpiry.orgTimeZoneCache = 'Europe/London';
        DocGen_Signature_Request__c req = new DocGen_Signature_Request__c(
            Status__c = 'Sent',
            Require_Email_Verification__c = false,
            Expires_At__c = Datetime.newInstanceGmt(2027, 1, 1, 14, 30, 0)
        );
        insert req;

        DocGenSignatureEmailService.capturedForTest = new List<Messaging.SingleEmailMessage>();
        Test.startTest();
        DocGenSignatureEmailService.sendSignatureRequestEmails(oneSigner(), 'Quote 42', req.Id);
        Test.stopTest();

        Assert.areEqual(1, DocGenSignatureEmailService.capturedForTest.size());
        Messaging.SingleEmailMessage m = DocGenSignatureEmailService.capturedForTest[0];
        Assert.areEqual('Quote 42', m.getSubject(), 'no [V] prefix with verification off');
        String html = m.getHtmlBody();
        Assert.isTrue(html.contains('until Friday 1 January 2027 / Friday 1 January 2027, 14:30 / '), html);
        Assert.isFalse(html.contains(' / h<'), '{ExpirationHours} still resolves: ' + html);
        Assert.isTrue(html.contains('NOCODE') && !html.contains('<p>CODE</p>'), html);
        Assert.isTrue(html.contains('NOMSG') && !html.contains('MSG:'), 'generic default line is not a message');
        Assert.areEqual(UserInfo.getUserEmail(), m.getReplyTo());
    }

    @IsTest
    static void requestSend_verificationInheritedWithTypedMessage() {
        setOwa();
        insertRequestTemplate();
        // Legacy request: no stamp, verification not resolved (null means required).
        DocGen_Signature_Request__c req = new DocGen_Signature_Request__c(Status__c = 'Sent');
        insert req;

        DocGenSignatureEmailService.capturedForTest = new List<Messaging.SingleEmailMessage>();
        Test.startTest();
        DocGenSignatureEmailService.sendSignatureRequestEmails(
            oneSigner(),
            'Quote 43',
            req.Id,
            'Prices held to month end'
        );
        Test.stopTest();

        Messaging.SingleEmailMessage m = DocGenSignatureEmailService.capturedForTest[0];
        Assert.areEqual('[V] Quote 43', m.getSubject());
        String html = m.getHtmlBody();
        Assert.isTrue(html.contains('<p>CODE</p>') && !html.contains('NOCODE'), html);
        Assert.isTrue(html.contains('MSG:Prices held to month end'), html);
        DocGen_Signature_Request__c created = [SELECT CreatedDate FROM DocGen_Signature_Request__c WHERE Id = :req.Id];
        String legacyDate = DocGenSignatureExpiry.formatDate(created.CreatedDate.addHours(48));
        Assert.isTrue(html.contains('until ' + legacyDate + ' /'), 'legacy expiry = CreatedDate + 48 h: ' + html);
    }

    @IsTest
    static void reminderSend_templateDefaultMessageCountsAsMessage() {
        setOwa();
        insert new DocGen_Email_Template__c(
            Name = 'Token test reminder',
            Type__c = DocGenEmailTemplateService.TYPE_REMINDER,
            Layout_Mode__c = DocGenEmailTemplateService.MODE_FULL_HTML,
            Subject__c = 'Reminder',
            Body_Html__c = '{#if HasMessage}HAS{/if}{#if !HasMessage}NONE{/if}',
            Is_Active__c = true
        );
        DocGenEmailTemplateService.clearCache();
        DocGen_Template__c tpl = new DocGen_Template__c(
            Name = 'Quote',
            Base_Object_API__c = 'Account',
            Type__c = 'HTML',
            Output_Format__c = 'PDF',
            Default_Email_Message__c = 'Please review.'
        );
        insert tpl;
        DocGen_Signature_Request__c req = new DocGen_Signature_Request__c(Status__c = 'Sent', Template__c = tpl.Id);
        insert req;

        DocGenSignatureEmailService.capturedForTest = new List<Messaging.SingleEmailMessage>();
        Test.startTest();
        DocGenSignatureEmailService.sendSignatureReminderEmails(oneSigner(), 'Quote 44', req.Id);
        Test.stopTest();
        Assert.areEqual('HAS', DocGenSignatureEmailService.capturedForTest[0].getHtmlBody());
    }

    // ---------------------------------------------------------------------
    // #26 — Completion Confirmation Reply-To
    // ---------------------------------------------------------------------

    @IsTest
    static void completion_setsReplyToCreator() {
        setOwa();
        DocGen_Signature_Request__c req = new DocGen_Signature_Request__c(Status__c = 'Signed');
        insert req;
        insert new DocGen_Signer__c(
            Signature_Request__c = req.Id,
            Signer_Name__c = 'Alex',
            Signer_Email__c = 'alex@example.com',
            Role_Name__c = 'Signer',
            Secure_Token__c = EncodingUtil.convertToHex(Crypto.generateAesKey(256)),
            Status__c = 'Signed',
            Sort_Order__c = 1
        );

        DocGenSignatureEmailService.capturedForTest = new List<Messaging.SingleEmailMessage>();
        Test.startTest();
        DocGenSignatureEmailService.sendSignerCompletionEmails(req.Id);
        Test.stopTest();

        Assert.areEqual(1, DocGenSignatureEmailService.capturedForTest.size());
        Assert.areEqual(UserInfo.getUserEmail(), DocGenSignatureEmailService.capturedForTest[0].getReplyTo());
    }

    @IsTest
    static void creatorReplyTo_skipsMissingAndNoReply() {
        Assert.isNull(DocGenSignatureEmailService.creatorReplyTo(null));
        Assert.areEqual(UserInfo.getUserEmail(), DocGenSignatureEmailService.creatorReplyTo(UserInfo.getUserId()));
        User noReply = new User(
            Alias = 'nrply',
            Email = 'noreply@example.com',
            EmailEncodingKey = 'UTF-8',
            LastName = 'NoReply',
            LanguageLocaleKey = 'en_US',
            LocaleSidKey = 'en_GB',
            ProfileId = UserInfo.getProfileId(),
            TimeZoneSidKey = 'Europe/London',
            Username = 'noreply.' + System.currentTimeMillis() + '@example.com.docgen'
        );
        insert noReply;
        Assert.isNull(DocGenSignatureEmailService.creatorReplyTo(noReply.Id));
    }

    // ---------------------------------------------------------------------
    // #27 — {RecordUrl} / {RequestUrl}
    // ---------------------------------------------------------------------

    @IsTest
    static void recordUrl_buildsLightningLinks() {
        Account acc = new Account(Name = 'Link test');
        insert acc;
        String base = URL.getOrgDomainUrl().toExternalForm();
        Assert.areEqual(
            base + '/lightning/r/Account/' + acc.Id + '/view',
            DocGenSignatureEmailService.recordUrl(String.valueOf(acc.Id))
        );
        Assert.areEqual('', DocGenSignatureEmailService.recordUrl(null));
        Assert.areEqual('', DocGenSignatureEmailService.recordUrl('not-an-id'));
    }

    @IsTest
    static void senderNotices_carryRecordAndRequestUrls() {
        setOwa();
        Account acc = new Account(Name = 'Notice test');
        insert acc;
        List<DocGen_Email_Template__c> tpls = new List<DocGen_Email_Template__c>();
        for (
            String type : new List<String>{
                DocGenEmailTemplateService.TYPE_SIGNER_COMPLETED,
                DocGenEmailTemplateService.TYPE_ALL_SIGNED,
                DocGenEmailTemplateService.TYPE_DECLINED
            }
        ) {
            tpls.add(
                new DocGen_Email_Template__c(
                    Name = 'Links ' + type,
                    Type__c = type,
                    Layout_Mode__c = DocGenEmailTemplateService.MODE_FULL_HTML,
                    Subject__c = type,
                    Body_Html__c = 'R={RecordUrl}|Q={RequestUrl}',
                    Is_Active__c = true
                )
            );
        }
        insert tpls;
        DocGenEmailTemplateService.clearCache();
        DocGen_Signature_Request__c req = new DocGen_Signature_Request__c(
            Status__c = 'Sent',
            Related_Record_Id__c = acc.Id
        );
        insert req;
        DocGen_Signer__c signer = new DocGen_Signer__c(
            Signature_Request__c = req.Id,
            Signer_Name__c = 'Alex',
            Signer_Email__c = 'alex@example.com',
            Role_Name__c = 'Signer',
            Status__c = 'Signed',
            Sort_Order__c = 1
        );

        DocGenSignatureEmailService.capturedForTest = new List<Messaging.SingleEmailMessage>();
        Test.startTest();
        DocGenSignatureEmailService.sendSignerCompletedNotification(req.Id, signer);
        DocGenSignatureEmailService.sendAllSignedNotification(req.Id);
        DocGenSignatureEmailService.sendDeclineNotification(req.Id, signer, 'No thanks');
        Test.stopTest();

        String base = URL.getOrgDomainUrl().toExternalForm();
        String expected =
            'R=' +
            base +
            '/lightning/r/Account/' +
            acc.Id +
            '/view|Q=' +
            base +
            '/lightning/r/' +
            DocGen_Signature_Request__c.sObjectType.getDescribe().getName() +
            '/' +
            req.Id +
            '/view';
        Assert.areEqual(3, DocGenSignatureEmailService.capturedForTest.size());
        for (Messaging.SingleEmailMessage m : DocGenSignatureEmailService.capturedForTest) {
            Assert.areEqual(expected, m.getHtmlBody().unescapeHtml4(), m.getSubject());
        }
    }

    // ---------------------------------------------------------------------
    // Editor: chips, flags, samples and branch preview
    // ---------------------------------------------------------------------

    @IsTest
    static void editor_offersNewTokensAndFlags() {
        Map<String, Map<String, Object>> byType = new Map<String, Map<String, Object>>();
        for (Map<String, Object> row : DocGenEmailTemplateController.getTemplates()) {
            byType.put((String) row.get('type'), row);
        }
        List<String> requestTokens = (List<String>) byType.get(DocGenEmailTemplateService.TYPE_REQUEST).get('tokens');
        Assert.isTrue(requestTokens.contains('ExpirationDate') && requestTokens.contains('ExpirationDateTime'));
        Assert.isTrue(requestTokens.contains('ExpirationHours'), '{ExpirationHours} stays');
        List<String> requestFlags = (List<String>) byType.get(DocGenEmailTemplateService.TYPE_REQUEST).get('flags');
        Assert.isTrue(requestFlags.contains('RequiresVerification') && requestFlags.contains('HasMessage'));
        for (
            String type : new List<String>{
                DocGenEmailTemplateService.TYPE_SIGNER_COMPLETED,
                DocGenEmailTemplateService.TYPE_ALL_SIGNED,
                DocGenEmailTemplateService.TYPE_DECLINED
            }
        ) {
            List<String> t = (List<String>) byType.get(type).get('tokens');
            Assert.isTrue(t.contains('RecordUrl') && t.contains('RequestUrl'), type);
        }
        Map<String, String> samples = DocGenEmailTemplateController.sampleTokens(
            DocGenEmailTemplateService.TYPE_REQUEST
        );
        Assert.isTrue(String.isNotBlank(samples.get('ExpirationDate')));
        Assert.isTrue(samples.get('RecordUrl').contains('/lightning/r/'));
        Assert.areEqual('true', samples.get(DocGenEmailTemplateService.FLAG_PREFIX + 'RequiresVerification'));
    }

    @IsTest
    static void editor_previewShowsEachBranch() {
        Map<String, Object> data = new Map<String, Object>{
            'type' => DocGenEmailTemplateService.TYPE_REQUEST,
            'subject' => '{#if !RequiresVerification}No code: {/if}{DocumentTitle}',
            'bodyHtml' => '{#if RequiresVerification}ON{/if}{#if !RequiresVerification}OFF{/if}',
            'layoutMode' => DocGenEmailTemplateService.MODE_FULL_HTML
        };
        Test.startTest();
        DocGenEmailTemplateService.RenderedEmail flagOn = DocGenEmailTemplateController.renderPreview(data);
        data.put('previewFlags', new Map<Object, Object>{ 'RequiresVerification' => false, 'HasMessage' => true });
        DocGenEmailTemplateService.RenderedEmail flagOff = DocGenEmailTemplateController.renderPreview(data);
        Test.stopTest();
        Assert.areEqual('ON', flagOn.htmlBody);
        Assert.areEqual('Master Services Agreement', flagOn.subject);
        Assert.areEqual('OFF', flagOff.htmlBody);
        Assert.areEqual('No code: Master Services Agreement', flagOff.subject);
    }
}
