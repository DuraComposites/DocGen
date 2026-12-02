// Dura Composites Ltd. (new file)
/**
 * #25 copy recipients: a person on a signature request who receives the document but never
 * signs. Covers the send (who is emailed, tokens, links), the email flags, completion and
 * revoked recipients, reminders, the signing page and its write endpoints, the sequential
 * turn, the {#Signatures} rows, the Flow input mapping and the Signature Status card.
 */
@IsTest
private class DocGenCopyRecipientsTest {
    private static final String FAKE_OWA = '0D2000000000001AAA';

    private static void setOwa() {
        DocGen_Settings__c st = DocGen_Settings__c.getOrgDefaults();
        st.Signature_OWA_Id__c = FAKE_OWA;
        upsert st;
    }

    /** Request, reminder, revoked and completion templates that print which flag is on. */
    private static void insertFlagTemplates() {
        List<DocGen_Email_Template__c> tpls = new List<DocGen_Email_Template__c>();
        for (
            String type : new List<String>{
                DocGenEmailTemplateService.TYPE_REQUEST,
                DocGenEmailTemplateService.TYPE_REMINDER,
                DocGenEmailTemplateService.TYPE_REVOKED,
                DocGenEmailTemplateService.TYPE_COMPLETION
            }
        ) {
            tpls.add(
                new DocGen_Email_Template__c(
                    Name = 'Copy test ' + type,
                    Type__c = type,
                    Layout_Mode__c = DocGenEmailTemplateService.MODE_FULL_HTML,
                    Subject__c = type + ' {SignerName}',
                    Body_Html__c = '{#if IsSigner}SIGNER{/if}{#if IsCopy}COPY{/if}',
                    Is_Active__c = true
                )
            );
        }
        insert tpls;
        DocGenEmailTemplateService.clearCache();
    }

    private static Map<String, Object> input(String name, String recipientType, String copyWhen) {
        Map<String, Object> m = new Map<String, Object>{
            'signerName' => name,
            'signerEmail' => name.toLowerCase() + '@example.com',
            'roleName' => 'Signer'
        };
        if (recipientType != null) {
            m.put('recipientType', recipientType);
        }
        if (copyWhen != null) {
            m.put('copyWhen', copyWhen);
        }
        return m;
    }

    private static DocGen_Signature_Request__c newRequest(String order) {
        DocGen_Signature_Request__c req = new DocGen_Signature_Request__c(
            Status__c = 'Sent',
            Signing_Order__c = order,
            Require_Email_Verification__c = false,
            Expires_At__c = System.now().addDays(10)
        );
        insert req;
        return req;
    }

    private static List<DocGenSignatureSenderController.SignerResult> send(
        Id requestId,
        List<Map<String, Object>> inputs
    ) {
        return DocGenSignatureSenderController.createSignersAndNotify(
            requestId,
            null,
            'Quote 1',
            inputs,
            true,
            '/apex/DocGenSignaturePdf',
            null,
            null,
            null,
            null
        );
    }

    private static DocGen_Signer__c recipient(Id requestId, String name, String type, String copyWhen, String status) {
        return new DocGen_Signer__c(
            Signature_Request__c = requestId,
            Signer_Name__c = name,
            Signer_Email__c = name.toLowerCase() + '@example.com',
            Role_Name__c = 'Signer',
            Recipient_Type__c = type,
            Copy_When__c = copyWhen,
            Secure_Token__c = copyWhen == DocGenRecipientTypes.WHEN_ON_COMPLETION
                ? null
                : EncodingUtil.convertToHex(Crypto.generateAesKey(256)),
            Status__c = status
        );
    }

    /** A user with only the DocGen User permission set, for code that reads WITH USER_MODE. */
    private static User docGenUser() {
        Profile p = [SELECT Id FROM Profile WHERE Name = 'Standard User' LIMIT 1];
        String unique = String.valueOf(Crypto.getRandomInteger()).replace('-', '');
        User u = new User(
            ProfileId = p.Id,
            Username = 'copy.recipients.' + unique + '@example.com.test',
            Email = 'copy.recipients@example.com',
            LastName = 'Copy',
            Alias = 'ccopy',
            TimeZoneSidKey = 'Europe/London',
            LocaleSidKey = 'en_GB',
            EmailEncodingKey = 'UTF-8',
            LanguageLocaleKey = 'en_US'
        );
        // In its own context, so the user can be created after the test's records (no MIXED_DML_OPERATION).
        System.runAs(new User(Id = UserInfo.getUserId())) {
            insert u;
            insert new PermissionSetAssignment(
                AssigneeId = u.Id,
                PermissionSetId = [SELECT Id FROM PermissionSet WHERE Name = 'DocGen_User' LIMIT 1]
                .Id
            );
        }
        return u;
    }

    private static Map<String, String> bodiesByRecipient() {
        Map<String, String> out = new Map<String, String>();
        for (Messaging.SingleEmailMessage m : DocGenSignatureEmailService.capturedForTest) {
            out.put(m.getToAddresses()[0], m.getHtmlBody());
        }
        return out;
    }

    // ---------------------------------------------------------------------
    // Recipient type rules
    // ---------------------------------------------------------------------

    @IsTest
    static void normalise_acceptsVariantsAndRejectsUnknown() {
        Assert.areEqual('Signer', DocGenRecipientTypes.normaliseType(null));
        Assert.areEqual('Signer', DocGenRecipientTypes.normaliseType(' signs '));
        Assert.areEqual('Copy', DocGenRecipientTypes.normaliseType('copy'));
        Assert.areEqual('Copy', DocGenRecipientTypes.normaliseType('CC'));
        Assert.areEqual('On_Send', DocGenRecipientTypes.normaliseWhen(''));
        Assert.areEqual('On_Send', DocGenRecipientTypes.normaliseWhen('on send'));
        Assert.areEqual('On_Completion', DocGenRecipientTypes.normaliseWhen('When complete'));
        Assert.areEqual('On_Completion', DocGenRecipientTypes.normaliseWhen('On_Completion'));
        for (String bad : new List<String>{ 'viewer', 'later' }) {
            try {
                if (bad == 'viewer') {
                    DocGenRecipientTypes.normaliseType(bad);
                } else {
                    DocGenRecipientTypes.normaliseWhen(bad);
                }
                Assert.fail('expected a refusal for ' + bad);
            } catch (DocGenException e) {
                Assert.isTrue(e.getMessage().contains(bad), e.getMessage());
            }
        }
        DocGen_Signer__c blank = new DocGen_Signer__c();
        Assert.isFalse(DocGenRecipientTypes.isCopy(blank), 'blank means Signer (rows from before #25)');
        Assert.isFalse(DocGenRecipientTypes.isCopy(null));
        Assert.isTrue(
            DocGenRecipientTypes.isCompletionOnlyCopy(
                new DocGen_Signer__c(Recipient_Type__c = 'Copy', Copy_When__c = 'On_Completion')
            )
        );
        Assert.areEqual(
            1,
            DocGenRecipientTypes.signersOnly(
                    new List<DocGen_Signer__c>{ blank, new DocGen_Signer__c(Recipient_Type__c = 'Copy') }
                )
                .size()
        );
    }

    // ---------------------------------------------------------------------
    // Send
    // ---------------------------------------------------------------------

    @IsTest
    static void send_parallel_copiesOnSendEmailedCompletionCopiesNot() {
        setOwa();
        insertFlagTemplates();
        DocGen_Signature_Request__c req = newRequest('Parallel');
        DocGenSignatureEmailService.capturedForTest = new List<Messaging.SingleEmailMessage>();

        Test.startTest();
        List<DocGenSignatureSenderController.SignerResult> results = send(
            req.Id,
            new List<Map<String, Object>>{
                input('Sam', null, null),
                input('Olly', 'Copy', null),
                input('Ena', 'Copy', 'On_Completion')
            }
        );
        Test.stopTest();

        Assert.areEqual(3, results.size());
        Assert.areEqual('Signer', results[0].recipientType);
        Assert.isNotNull(results[0].signerUrl);
        Assert.areEqual('Copy', results[1].recipientType);
        Assert.areEqual('On_Send', results[1].copyWhen);
        Assert.isNotNull(results[1].signerUrl, 'an On_Send copy gets a view link');
        Assert.areEqual('On_Completion', results[2].copyWhen);
        Assert.isNull(results[2].signerUrl, 'an On_Completion copy gets no link');

        Map<String, DocGen_Signer__c> rows = new Map<String, DocGen_Signer__c>();
        for (DocGen_Signer__c s : [
            SELECT Signer_Name__c, Recipient_Type__c, Copy_When__c, Secure_Token__c, Form_Field_Keys__c, Status__c
            FROM DocGen_Signer__c
            WHERE Signature_Request__c = :req.Id
        ]) {
            rows.put(s.Signer_Name__c, s);
        }
        Assert.areEqual('Signer', rows.get('Sam').Recipient_Type__c);
        Assert.isNull(rows.get('Sam').Copy_When__c);
        Assert.areEqual('Copy', rows.get('Olly').Recipient_Type__c);
        Assert.areEqual('none', rows.get('Olly').Form_Field_Keys__c, 'a copy fills no inputs');
        Assert.isNotNull(rows.get('Olly').Secure_Token__c);
        Assert.isNull(rows.get('Ena').Secure_Token__c, 'no token until the end');
        Assert.areEqual('Pending', rows.get('Ena').Status__c);

        Map<String, String> bodies = bodiesByRecipient();
        Assert.areEqual(2, bodies.size(), 'the signer and the On_Send copy, not the On_Completion copy');
        Assert.areEqual('SIGNER', bodies.get('sam@example.com'));
        Assert.areEqual('COPY', bodies.get('olly@example.com'));
        Assert.isFalse(bodies.containsKey('ena@example.com'));
    }

    @IsTest
    static void send_sequential_copyTakesNoTurn() {
        setOwa();
        insertFlagTemplates();
        DocGen_Signature_Request__c req = newRequest('Sequential');
        DocGenSignatureEmailService.capturedForTest = new List<Messaging.SingleEmailMessage>();

        Test.startTest();
        send(
            req.Id,
            new List<Map<String, Object>>{
                input('Olly', 'Copy', 'On_Send'),
                input('Sam', 'Signer', null),
                input('Tia', null, null)
            }
        );
        Test.stopTest();

        Map<String, String> bodies = bodiesByRecipient();
        Assert.areEqual(2, bodies.size(), 'the copy now, plus only the first signer');
        Assert.isTrue(bodies.containsKey('olly@example.com'));
        Assert.isTrue(bodies.containsKey('sam@example.com'), 'a copy ahead in the list does not use the first turn');
        Assert.isFalse(bodies.containsKey('tia@example.com'));

        DocGen_Signer__c sam = [SELECT Id FROM DocGen_Signer__c WHERE Signer_Name__c = 'Sam' LIMIT 1];
        Assert.isTrue(
            DocGenSignatureController.signersAhead(sam.Id).isEmpty(),
            'a copy before the first signer is never waited on'
        );
        DocGen_Signer__c tia = [SELECT Id FROM DocGen_Signer__c WHERE Signer_Name__c = 'Tia' LIMIT 1];
        Assert.areEqual(new List<String>{ 'Sam' }, DocGenSignatureController.signersAhead(tia.Id));
    }

    @IsTest
    static void send_refusesCopiesOnly() {
        DocGen_Signature_Request__c req = newRequest('Parallel');
        try {
            send(req.Id, new List<Map<String, Object>>{ input('Olly', 'Copy', null) });
            Assert.fail('a request with nobody to sign must be refused');
        } catch (DocGenException e) {
            Assert.isTrue(e.getMessage().contains('must sign'), e.getMessage());
        }
        Assert.areEqual(0, [SELECT COUNT() FROM DocGen_Signer__c WHERE Signature_Request__c = :req.Id]);
    }

    // ---------------------------------------------------------------------
    // Flow input mapping
    // ---------------------------------------------------------------------

    @IsTest
    static void flow_mapsRecipientTypeAndCopyWhen() {
        DocGenSignatureFlowAction.Request r = new DocGenSignatureFlowAction.Request();
        r.assignFieldsPerSigner = true;
        r.signerRecords = new List<DocGenSigner>();
        DocGenSigner signer = new DocGenSigner();
        signer.name = 'Sam';
        signer.email = 'sam@example.com';
        signer.formFieldKeys = 'PO_Number';
        DocGenSigner copy = new DocGenSigner();
        copy.name = 'Ena';
        copy.email = 'ena@example.com';
        copy.recipientType = 'copy';
        copy.copyWhen = 'when complete';
        copy.formFieldKeys = 'PO_Number';
        r.signerRecords.add(signer);
        r.signerRecords.add(copy);

        List<Map<String, Object>> inputs = DocGenSignatureFlowAction.buildSignerInputs(r);
        Assert.areEqual('Signer', inputs[0].get('recipientType'));
        Assert.isFalse(inputs[0].containsKey('copyWhen'));
        Assert.isTrue(inputs[0].containsKey('formFieldKeys'));
        Assert.areEqual('Copy', inputs[1].get('recipientType'));
        Assert.areEqual('On_Completion', inputs[1].get('copyWhen'));
        Assert.isFalse(inputs[1].containsKey('formFieldKeys'), 'a copy is never given inputs');

        copy.recipientType = 'reviewer';
        try {
            DocGenSignatureFlowAction.buildSignerInputs(r);
            Assert.fail('an unknown recipient type must stop the Flow');
        } catch (DocGenException e) {
            Assert.isTrue(e.getMessage().contains('reviewer'));
        }
    }

    // ---------------------------------------------------------------------
    // Completion, revoke, reminders
    // ---------------------------------------------------------------------

    @IsTest
    static void completion_everyCopyGetsTheSignedPdf() {
        setOwa();
        insertFlagTemplates();
        DocGen_Signature_Request__c req = newRequest('Parallel');
        insert new List<DocGen_Signer__c>{
            recipient(req.Id, 'Sam', null, null, 'Signed'),
            recipient(req.Id, 'Olly', 'Copy', 'On_Send', 'Viewed'),
            recipient(req.Id, 'Ena', 'Copy', 'On_Completion', 'Pending')
        };
        DocGenSignatureEmailService.capturedForTest = new List<Messaging.SingleEmailMessage>();

        Test.startTest();
        DocGenSignatureEmailService.sendSignerCompletionEmails(req.Id, Blob.valueOf('%PDF-1.4 test'), 'Quote 1.pdf');
        Test.stopTest();

        Map<String, String> bodies = bodiesByRecipient();
        Assert.areEqual(3, bodies.size());
        Assert.areEqual('SIGNER', bodies.get('sam@example.com'));
        Assert.areEqual('COPY', bodies.get('olly@example.com'));
        Assert.areEqual('COPY', bodies.get('ena@example.com'));
        for (Messaging.SingleEmailMessage m : DocGenSignatureEmailService.capturedForTest) {
            Assert.areEqual(UserInfo.getUserEmail(), m.getReplyTo(), 'Reply-To the creator, as #26');
            Assert.areEqual(1, m.getFileAttachments().size(), 'the signed PDF rides along');
        }
    }

    @IsTest
    static void revoked_onlyRecipientsWhoKnew() {
        setOwa();
        insertFlagTemplates();
        DocGen_Signature_Request__c req = newRequest('Parallel');
        insert new List<DocGen_Signer__c>{
            recipient(req.Id, 'Sam', 'Signer', null, 'Viewed'),
            recipient(req.Id, 'Olly', 'Copy', 'On_Send', 'Pending'),
            recipient(req.Id, 'Ena', 'Copy', 'On_Completion', 'Pending')
        };
        DocGenSignatureEmailService.capturedForTest = new List<Messaging.SingleEmailMessage>();

        Test.startTest();
        DocGenSignatureEmailService.sendSignerRevokedEmails(req.Id);
        Test.stopTest();

        Map<String, String> bodies = bodiesByRecipient();
        Assert.areEqual(2, bodies.size());
        Assert.areEqual('SIGNER', bodies.get('sam@example.com'));
        Assert.areEqual('COPY', bodies.get('olly@example.com'));
        Assert.isFalse(bodies.containsKey('ena@example.com'), 'a When complete copy never knew about it');
    }

    @IsTest
    static void reminders_skipCopies() {
        setOwa();
        insertFlagTemplates();
        DocGen_Signature_Request__c req = newRequest('Parallel');
        req.Reminder_Every_Days__c = 1;
        update req;
        Test.setCreatedDate(req.Id, System.now().addDays(-3));
        insert new List<DocGen_Signer__c>{
            recipient(req.Id, 'Sam', null, null, 'Pending'),
            recipient(req.Id, 'Olly', 'Copy', 'On_Send', 'Viewed')
        };
        DocGenSignatureEmailService.capturedForTest = new List<Messaging.SingleEmailMessage>();

        Test.startTest();
        Integer sent = DocGenSignatureReminderRules.sendDueReminders();
        Test.stopTest();

        Assert.areEqual(1, sent, 'only the signer is reminded');
        Map<String, String> bodies = bodiesByRecipient();
        Assert.areEqual(new Set<String>{ 'sam@example.com' }, bodies.keySet());
        Assert.areEqual('SIGNER', bodies.get('sam@example.com'));
    }

    @IsTest
    static void resend_skipsCompletionCopies() {
        setOwa();
        insertFlagTemplates();
        DocGen_Signature_Request__c req = newRequest('Parallel');
        insert new List<DocGen_Signer__c>{
            recipient(req.Id, 'Sam', null, null, 'Pending'),
            recipient(req.Id, 'Olly', 'Copy', 'On_Send', 'Viewed'),
            recipient(req.Id, 'Ena', 'Copy', 'On_Completion', 'Pending')
        };
        DocGenSignatureEmailService.capturedForTest = new List<Messaging.SingleEmailMessage>();

        Test.startTest();
        DocGenSignatureSenderController.resendSignatureRequest(req.Id);
        Test.stopTest();

        Map<String, String> bodies = bodiesByRecipient();
        Assert.areEqual(2, bodies.size());
        Assert.areEqual('COPY', bodies.get('olly@example.com'));
        Assert.isNull(
            [SELECT Secure_Token__c FROM DocGen_Signer__c WHERE Signer_Name__c = 'Ena' LIMIT 1].Secure_Token__c,
            'a When complete copy still has no link'
        );
    }

    // ---------------------------------------------------------------------
    // Signing page and write endpoints
    // ---------------------------------------------------------------------

    @IsTest
    static void signingPage_copyIsReadOnlyAndCannotAct() {
        DocGen_Signature_Request__c req = newRequest('Parallel');
        DocGen_Signer__c sam = recipient(req.Id, 'Sam', null, null, 'Pending');
        DocGen_Signer__c olly = recipient(req.Id, 'Olly', 'Copy', 'On_Send', 'Pending');
        sam.Sort_Order__c = 1;
        olly.Sort_Order__c = 2;
        insert new List<DocGen_Signer__c>{ sam, olly };

        Test.startTest();
        DocGenSignatureController.SignatureInitResponse res = DocGenSignatureController.validateToken(
            olly.Secure_Token__c
        );
        Test.stopTest();

        Assert.isTrue(res.isValid, String.valueOf(res));
        Assert.isTrue(res.isCopy);
        Assert.areEqual(DocGenRecipientTypes.COPY_NOTICE, res.copyNotice);
        Assert.isFalse(res.showDecline);
        Assert.areEqual(0, res.formFields.size());
        Assert.areEqual(0, res.attachmentCount);
        Assert.areEqual(1, res.totalSigners, 'copies are not counted as signers');
        Assert.areEqual(
            'Viewed',
            [SELECT Status__c FROM DocGen_Signer__c WHERE Id = :olly.Id].Status__c,
            'Pending to Viewed is the only status change a copy makes'
        );

        try {
            DocGenSignatureController.assertSignerTurn(olly.Id);
            Assert.fail('a copy has no turn to sign');
        } catch (Exception e) {
            Assert.isTrue(e.getMessage().contains('No signature is needed'), e.getMessage());
        }
        try {
            DocGenSignatureController.declineSignature(olly.Secure_Token__c, 'no', '127.0.0.1', 'test');
            Assert.fail('a copy cannot decline');
        } catch (Exception e) {
            Assert.isTrue(e.getMessage().contains('No signature is needed'), e.getMessage());
        }
        Map<String, Object> confirm = DocGenSignatureController.confirmAttachmentsReviewed(olly.Secure_Token__c);
        Assert.areEqual(false, confirm.get('success'));
        Assert.isFalse(DocGenSignatureController.isCopyRecipient(sam.Id, null));
        Assert.isTrue(DocGenSignatureController.isCopyRecipient(null, olly.Secure_Token__c));
        Assert.isFalse(DocGenSignatureController.isCopyRecipient(null, null));
    }

    // ---------------------------------------------------------------------
    // {#Signatures} rows
    // ---------------------------------------------------------------------

    @IsTest
    static void signaturesRows_leaveCopiesOut() {
        DocGen_Signature_Request__c req = newRequest('Parallel');
        DocGen_Signer__c sam = recipient(req.Id, 'Sam', null, null, 'Pending');
        DocGen_Signer__c olly = recipient(req.Id, 'Olly', 'Copy', 'On_Send', 'Pending');
        DocGen_Signer__c tia = recipient(req.Id, 'Tia', 'Signer', null, 'Pending');
        sam.Sort_Order__c = 1;
        olly.Sort_Order__c = 2;
        tia.Sort_Order__c = 3;
        insert new List<DocGen_Signer__c>{ sam, olly, tia };

        List<Map<String, Object>> live = DocGenSignatureService.buildSignerLoopData(req.Id);
        Assert.areEqual(2, live.size());
        Assert.areEqual('Tia', live[1].get('RegisteredName'));
        Assert.areEqual(DocGenSignatureService.signHereAnchor(3), live[1].get('SignHere'));

        List<Map<String, Object>> pending = DocGenSignatureService.buildPendingSignerLoopData(
            new List<Map<String, Object>>{
                input('Sam', null, null),
                input('Olly', 'Copy', null),
                input('Tia', null, null)
            }
        );
        Assert.areEqual(2, pending.size());
        Assert.areEqual(
            DocGenSignatureService.signHereAnchor(3),
            pending[1].get('SignHere'),
            'anchors keep each signer\'s place in the order'
        );
    }

    // ---------------------------------------------------------------------
    // Signature Status card
    // ---------------------------------------------------------------------

    @IsTest
    static void statusCard_listsCopiesApart() {
        Account acc = new Account(Name = 'Copy test');
        insert acc;
        DocGen_Signature_Request__c req = new DocGen_Signature_Request__c(
            Status__c = 'Sent',
            Related_Record_Id__c = acc.Id,
            Expires_At__c = System.now().addDays(5)
        );
        insert req;
        insert new List<DocGen_Signer__c>{
            recipient(req.Id, 'Sam', null, null, 'Pending'),
            recipient(req.Id, 'Tia', null, null, 'Signed'),
            recipient(req.Id, 'Olly', 'Copy', 'On_Send', 'Viewed'),
            recipient(req.Id, 'Ena', 'Copy', 'On_Completion', 'Pending')
        };

        // The card reads WITH USER_MODE, so run it as a DocGen User (as DocGenSignatureStatusControllerTest
        // does): the package build org's test user has no DocGen permission set and sees no fields.
        List<DocGenSignatureStatusController.RecordGroup> groups;
        System.runAs(docGenUser()) {
            Test.startTest();
            groups = DocGenSignatureStatusController.getTimeline(acc.Id, null);
            Test.stopTest();
        }

        DocGenSignatureStatusController.RequestStatus r = groups[0].requests[0];
        Assert.areEqual('Sam, Tia', r.signerNames);
        Assert.areEqual('Olly (on send), Ena (when complete)', r.copyNames);
        Assert.areEqual('1 of 2 signed', r.statusLabel, 'copies are not counted');
        Boolean copySent = false;
        for (DocGenSignatureStatusController.TimelineItem t : r.timeline) {
            if (t.text == 'Copy sent to Olly') {
                copySent = true;
            }
            if (t.kind == 'waiting') {
                Assert.isFalse(t.text.contains('Olly') || t.text.contains('Ena'), 'nobody waits on a copy');
            }
        }
        Assert.isTrue(copySent);
    }

    // ---------------------------------------------------------------------
    // Email editor
    // ---------------------------------------------------------------------

    @IsTest
    static void editor_offersRecipientFlags() {
        Map<String, List<String>> flagsByType = new Map<String, List<String>>();
        for (Map<String, Object> row : DocGenEmailTemplateController.getTemplates()) {
            flagsByType.put((String) row.get('type'), (List<String>) row.get('flags'));
        }
        for (
            String type : new List<String>{
                DocGenEmailTemplateService.TYPE_REQUEST,
                DocGenEmailTemplateService.TYPE_REVOKED,
                DocGenEmailTemplateService.TYPE_COMPLETION
            }
        ) {
            Assert.isTrue(flagsByType.get(type).contains('IsSigner'), type);
            Assert.isTrue(flagsByType.get(type).contains('IsCopy'), type);
        }
        Assert.isTrue(flagsByType.get(DocGenEmailTemplateService.TYPE_REMINDER).contains('IsSigner'));
        Assert.isFalse(
            flagsByType.get(DocGenEmailTemplateService.TYPE_REMINDER).contains('IsCopy'),
            'copies get no reminders'
        );
        Map<String, String> samples = DocGenEmailTemplateController.sampleTokens(
            DocGenEmailTemplateService.TYPE_REQUEST
        );
        Assert.areEqual('true', samples.get(DocGenEmailTemplateService.FLAG_PREFIX + 'IsSigner'));
        Assert.areEqual('false', samples.get(DocGenEmailTemplateService.FLAG_PREFIX + 'IsCopy'));
    }
}
