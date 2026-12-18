require 'fileutils'
require 'nokogiri'
require_relative '../../vendor/schematron-wrapper-saxon/lib/schematron'

module Sch
  module Validator

    CBC = "urn:oasis:names:specification:ubl:schema:xsd:CommonBasicComponents-2"
    CAC = "urn:oasis:names:specification:ubl:schema:xsd:CommonAggregateComponents-2"
    RAM = "urn:un:unece:uncefact:data:standard:ReusableAggregateBusinessInformationEntity:100"
    RSM = "urn:un:unece:uncefact:data:standard:CrossIndustryInvoice:100"

    class ValidationError < RuntimeError
    end

    class ValidationWarning < RuntimeError
    end

    # Formatted like a ResultHandler error: b2b_app reads the code after "FATAL:" and the text between
    # "]" and "{". With "ERROR:" it finds no code.
    DOCTYPE_ERROR = 'FATAL: [B2B-DOCTYPE] The document has a DOCTYPE declaration, which is not allowed {"id"=>"B2B-DOCTYPE", "flag"=>"fatal"}'

    class ResultHandler
      def initialize(validation_result)
        @document = Nokogiri::XML(validation_result) do |config|
          config.options = Nokogiri::XML::ParseOptions::NOBLANKS | Nokogiri::XML::ParseOptions::NOENT
          config.huge
        end
      end

      def errors
        build_result('fatal') + build_result('error') + unflagged_errors
      end

      def warnings
        build_result('warning')
      end

      def build_result(flag)
        collect("//svrl:failed-assert[@flag='#{flag}']|//svrl:successful-report[@flag='#{flag}']", flag)
      end

      # The FNFE Factur-X profile schematrons leave the severity off their asserts: of the 943 asserts in
      # FACTUR-X_EXTENDED 1.09.2, only 22 carry a flag. A failed assert is a rule the document broke, so an
      # unflagged one is an error.
      #
      # successful-report is deliberately left out. Those 521 elements are conformance notices ("Element
      # 'ram:Description' is marked as not used in the given context") that fire on valid documents, and
      # counting them would bury the real findings.
      def unflagged_errors
        collect('//svrl:failed-assert[not(@flag)]', 'error')
      end

      def collect(xpath, label)
        result = []
        @document.xpath(xpath).each do |element|
          h = element.attributes.map{|k,v| [k, v.to_s]}.to_h
          h.delete('test')
          description = element.xpath('./svrl:text').text.strip
          id = h['id']
          # Prefix unless the text starts with the id, bracketed or bare. An anywhere-in-text check missed FNFE
          # EXTENDED-CTC-FR messages that print computed values first ("Somme calculée : 0, … [BR-FREXT-CO-11] - …");
          # b2b_app reads the rule from the start, so the seller saw [Somme] (#96235).
          if id && !description.start_with?("[#{id}]", id)
            description = "[#{id}] #{description}"
          end
          result << "#{label.upcase}: #{description} #{h}"
        end
        result
      end
    end

    # - parts: how many parts of the wildcard should be validated (PINT)
    #    0 - only shared
    #    1..n - for each @
    def sch_validate(doc, parts = nil)
      return [DOCTYPE_ERROR], [] if doctype?(doc)

      errors = []
      warnings = []
      schematrons(doc, parts).each do |schematron_file|
        validation_result = Schematron::XSLT2.validate_stylesheet_file(xslt_path(schematron_file), doc)
        result_handler = ResultHandler.new(validation_result)
        errors += result_handler.errors
        warnings = warnings + result_handler.warnings
      end
      return errors, warnings
    end

    def sch_validate!(doc, parts = nil)
      errors, warnings = sch_validate(doc, parts)
      raise ValidationError.new((errors+warnings).join("\n")) if errors.any?
      raise ValidationWarning.new(warnings.join("\n")) if warnings.any?
      return true
    end

    def sch_validate_with_schematron_linked(doc, parts = nil, schematrons = nil)
      errors = []
      warnings = []
      schematrons ||= schematrons(doc, parts)
      if doctype?(doc)
        return [[[schematrons.first, DOCTYPE_ERROR]], []] if schematrons.any?
        return [[], []]
      end
      schematrons.each do |schematron_file|
        validation_result = Schematron::XSLT2.validate_stylesheet_file(xslt_path(schematron_file), doc)
        result_handler = ResultHandler.new(validation_result)
        result_handler.errors.each do |error|
          errors << [schematron_file, error]
        end
        result_handler.warnings.each do |warning|
          warnings << [schematron_file, warning]
        end
      end
      [errors, warnings]
    end

    def schematrons(doc, parts)
      if doc.is_a? Nokogiri::XML::Document
        doc_nokogiri = doc
      else
        doc_nokogiri = Nokogiri::XML(doc) { |c| c.huge }
      end
      # F10 e-reporting carries no CustomizationID; keyed on the Report root instead.
      if doc_nokogiri.root&.name == 'Report' && doc_nokogiri.root.at_xpath('ReportDocument')
        return %w(BR-FR-Flux10-Schematron_V1.0.sch)
      end

      # Assume UBL or CII
      # Read the document-level CustomizationID (direct child of the root element). Using the
      # descendant axis (//) would also match a CustomizationID inside an embedded document - e.g.
      # the UBL invoice carried in a SK TDD's pxs:ReportedDocument - and .text would concatenate
      # both into a string that matches no branch. Schematrons compare it with normalize-space,
      # so surrounding whitespace is stripped here too.
      customization_id = doc_nokogiri.xpath('/*/cbc:CustomizationID', cbc: CBC).text.strip
      if customization_id.empty?
        customization_id = doc_nokogiri.xpath('//ram:GuidelineSpecifiedDocumentContextParameter/ram:ID', ram: RAM).text
      end
      if customization_id.empty?
        customization_id = doc_nokogiri.xpath('//xmlns:CustomizationID').text
      end
      case customization_id
      when 'urn:cen.eu:en16931:2017#compliant#urn:fdc:peppol.eu:2017:poacc:billing:3.0'
        %w(CEN-EN16931-UBL.sch PEPPOL-EN16931-UBL.sch)
      when 'urn:cen.eu:en16931:2017#compliant#urn:fdc:peppol.eu:2017:poacc:selfbilling:3.0'
        %w(CEN-EN16931-UBL.sch PEPPOL-EN16931-UBL-SB.sch)
      when 'urn:cen.eu:en16931:2017#conformant#urn:fdc:peppol.eu:2017:poacc:billing:international:aunz:3.0'
        %w(AUNZ-UBL-validation.sch AUNZ-PEPPOL-validation.sch)
      when 'urn:cen.eu:en16931:2017#conformant#urn:fdc:peppol.eu:2017:poacc:selfbilling:international:aunz:3.0'
        %w(AUNZ-UBL-validation.sch AUNZ-PEPPOL-SB-validation.sch)
      when 'urn:www.cenbii.eu:transaction:biitrns010:ver2.0:extended:urn:www.peppol.eu:bis:peppol5a:ver2.0'
        %w(BIICORE-UBL-T10.sch BIIRULES-UBL-T10.sch OPENPEPPOLCORE-UBL-T10.sch OPENPEPPOL-UBL-T10.sch)
      when 'urn:cen.eu:en16931:2017#conformant#urn:fdc:peppol.eu:2017:poacc:billing:international:sg:3.0'
        %w(SG-Billing3-UBL.sch SG-Subset-CEN-EN16931-UBL.sch SG-Subset-PEPPOL-EN16931-UBL.sch)

      # PEPPOL Message Level Response 3.0 (T71)
      when 'urn:fdc:peppol.eu:poacc:trns:mlr:3'
        %w(PEPPOLBIS-T71.sch)

      # PEPPOL Invoice Response 3.0 (T111)
      when 'urn:fdc:peppol.eu:poacc:trns:invoice_response:3'
        %w(PEPPOLBIS-T111.sch)

      # Peppol Message Level Status (package 1.1.0, schematron 1.0.1): a C3 answer about one received message
      when 'urn:peppol:edec:mls:1.0'
        %w(peppol-mls-1.0.1.sch)

      # PEPPOL Despatch Advice transaction 3.1 (T16)
      when 'urn:fdc:peppol.eu:poacc:trns:despatch_advice:3'
        %w(PEPPOLBIS-T16.sch)

      # XRechnung UBL / CII
      when /^urn:cen.eu:en16931:2017#compliant#urn:xoev-de:kosit:standard:xrechnung_2.0/,
          /^urn:cen.eu:en16931:2017#compliant#urn:xeinkauf.de:kosit:xrechnung_2.0/
        if doc_nokogiri.root.name == 'Invoice'
          %w(CEN-EN16931-UBL.sch XRechnung-UBL-validation-Invoice_2.0.sch)
        elsif doc_nokogiri.root.name == 'CreditNote'
          %w(CEN-EN16931-UBL.sch XRechnung-UBL-validation-CreditNote_2.0.sch)
        else # CII
          %w(EN16931-CII-validation.sch XRechnung-CII-validation_2.0.sch)
        end

      # XRechnung UBL 2.1
      when /^urn:cen.eu:en16931:2017#compliant#urn:xoev-de:kosit:standard:xrechnung_2.1/,
           /^urn:cen.eu:en16931:2017#compliant#urn:xeinkauf.de:kosit:xrechnung_2.1/
        if doc_nokogiri.root.name == 'Invoice'
          %w(CEN-EN16931-UBL.sch XRechnung-UBL-validation-Invoice_2.1.sch)
        elsif doc_nokogiri.root.name == 'CreditNote'
          %w(CEN-EN16931-UBL.sch XRechnung-UBL-validation-CreditNote_2.1.sch)
        else
          %w(EN16931-CII-validation.sch XRechnung-CII-validation_2.1.sch)
        end

      # XRechnung UBL 2.2
      when /^urn:cen.eu:en16931:2017#compliant#urn:xoev-de:kosit:standard:xrechnung_2.2/,
           /^urn:cen.eu:en16931:2017#compliant#urn:xeinkauf.de:kosit:xrechnung_2.2/
        if doc_nokogiri.root.name == 'Invoice'
          %w(CEN-EN16931-UBL.sch XRechnung-UBL-validation-Invoice_2.2.sch)
        elsif doc_nokogiri.root.name == 'CreditNote'
          %w(CEN-EN16931-UBL.sch XRechnung-UBL-validation-CreditNote_2.2.sch)
        else
          %w(EN16931-CII-validation.sch XRechnung-CII-validation_2.2.sch)
        end

        # XRechnung UBL 2.3
      when /^urn:cen.eu:en16931:2017#compliant#urn:xoev-de:kosit:standard:xrechnung_2.3/,
           /^urn:cen.eu:en16931:2017#compliant#urn:xeinkauf.de:kosit:xrechnung_2.3/
        if doc_nokogiri.root.name == 'Invoice' || doc_nokogiri.root.name == 'CreditNote'
          %w(CEN-EN16931-UBL.sch XRechnung-UBL-validation_2.3.sch)
        else #'CrossIndustryInvoice'
          %w(EN16931-CII-validation.sch XRechnung-CII-validation_2.3.sch)
        end

      # XRechnung UBL 3.0
      when /^urn:cen.eu:en16931:2017#compliant#urn:xoev-de:kosit:standard:xrechnung_3.0/,
           /^urn:cen.eu:en16931:2017#compliant#urn:xeinkauf.de:kosit:xrechnung_3.0/
        if %w(Invoice CreditNote).include?(doc_nokogiri.root.name)
          %w(CEN-EN16931-UBL.sch XRechnung-UBL-validation_3.0.sch)
        else #'CrossIndustryInvoice'
          %w(EN16931-CII-validation.sch XRechnung-CII-validation_3.0.sch)
        end

      # Factur-X Profil MINIMUM
      when 'urn:factur-x.eu:1p0:minimum'
        %w(FACTUR-X_MINIMUM_V1.0.sch)

      # Factur-X Profil BASIC WL
      when 'urn:factur-x.eu:1p0:basicwl'
        add_br_fr_schematron_if_french(%w(FACTUR-X_BASIC-WL_V1.09.2.sch), doc_nokogiri)

      # Factur-X Profil BASIC (outside the mandatory French set: never BR-FR)
      when 'urn:cen.eu:en16931:2017#compliant#urn:factur-x.eu:1p0:basic'
        %w(EN16931-CII-validation-preprocessed.sch)

      # Factur-X Profil EN 16931 (COMFORT) (mandatory French set) — same bare URN
      # is also the UBL France CIUS BT-24 (#89461's UblFrProfileDetection), so
      # root-awareness matters here, unlike most other branches in this case.
      when 'urn:cen.eu:en16931:2017'
        if %w(Invoice CreditNote).include?(doc_nokogiri.root.name)
          add_br_fr_schematron_if_french_ubl(%w(CEN-EN16931-UBL.sch), doc_nokogiri)
        else
          add_br_fr_schematron_if_french(%w(EN16931-CII-validation-preprocessed.sch), doc_nokogiri)
        end

      # Factur-X Profil EXTENDED (mandatory French set)
      when 'urn:cen.eu:en16931:2017#conformant#urn:factur-x.eu:1p0:extended'
        add_br_fr_schematron_if_french(%w(FACTUR-X_EXTENDED_V1.09.2.sch), doc_nokogiri)

      # Factur-X EXTENDED-CTC-FR (FNFE V1.4.0.04, from 2026-10-01; AFNOR examples use
      # the dot form, XP Z12-012 the colon form). Also reached from UBL (#89461
      # UblFrProfileDetection). Unambiguously French, so no BT-23 guard (unlike the
      # bare-EN16931 branch above).
      # Peppol France Extended (urn:peppol:france:billing:extended:1.0) declares the
      # same profile: EXTENDED-CTC-FR + BR-FR (#96235). Previously ran BR-FR only,
      # letting through invoices the receiver rejected on profile rules (BR-FREXT-*,
      # BR-42). No CEN: EXTENDED-CTC-FR replaces some EN16931 rules with laxer ones
      # (XP Z12-014 §4.1.2).
      when 'urn:cen.eu:en16931:2017#conformant#urn.cpro.gouv.fr:1p0:extended-ctc-fr',
           'urn:cen.eu:en16931:2017#conformant#urn:cpro.gouv.fr:1p0:extended-ctc-fr',
           'urn:cen.eu:en16931:2017#conformant#urn:peppol:france:billing:extended:1.0'
        if %w(Invoice CreditNote).include?(doc_nokogiri.root.name)
          %w(EXTENDED-CTC-FR-UBL.sch BR-FR-Flux2-Schematron-UBL_V1.4.0.04.sch)
        else
          %w(EXTENDED-CTC-FR-CII.sch BR-FR-Flux2-Schematron-CII_V1.4.0.04.sch)
        end

      # NL CIUS / SimplerInvoicing
      when 'urn:cen.eu:en16931:2017#compliant#urn:fdc:nen.nl:nlcius:v1.0'
        %w(si-ubl-2.0.sch)

      # PEPPOL Order transaction
      when 'urn:fdc:peppol.eu:poacc:trns:order:3'
        %w(PEPPOLBIS-T01.sch)

      # PEPPOL Order Response transaction 3.0
      when 'urn:fdc:peppol.eu:poacc:trns:order_response:3'
        %w(PEPPOLBIS-T76.sch)

      # PEPPOL Order Agreement transaction 3.1
      when 'urn:fdc:peppol.eu:poacc:trns:order_agreement:3'
        %w(PEPPOLBIS-T110.sch)

      # PEPPOL Order Change transaction 3.0
      when 'urn:fdc:peppol.eu:poacc:trns:order_change:3'
        %w(PEPPOLBIS-T114.sch)

      # PEPPOL Order Cancellation transaction 3.0
      when 'urn:fdc:peppol.eu:poacc:trns:order_cancellation:3'
        %w(PEPPOLBIS-T115.sch)

      # PEPPOL Order Response Advanced transaction 3.0
      when 'urn:fdc:peppol.eu:poacc:trns:order_response_advanced:3'
        %w(PEPPOLBIS-T116.sch)

      # SG BIS Order balance 1
      when 'urn:fdc:imda.gov.sg:trns:order_balance:1'
        %w(SGBIS-TOB.sch)

      # CIUS-PT portugal
      when 'urn:cen.eu:en16931:2017#compliant#urn:feap.gov.pt:CIUS-PT::v1.0'
        %w(urn_feap.gov.pt_CIUS-PT_2.1.2.sch)

      # Andorra
      when 'urn:cen.eu:en16931:2017#compliant#urn:fdc:andorra'
        %w(CEN-EN16931-UBL.sch)

      # JP PINT Invoice v1.0
      when 'urn:peppol:pint:billing-1@jp-1'
        schemas = %w(PINT-billing-1-shared.sch PINT-JP-billing-1-aligned.sch)
        pint_schemas_to_validate(schemas, parts)

      # JP BIS Invoice for Non-tax Registered Businesses
      when 'urn:peppol:pint:nontaxinvoice-1@jp-1'
        schemas = %w(PINT-JP-nontaxinvoice-1-shared.sch PINT-JP-nontaxinvoice-1-aligned.sch)
        pint_schemas_to_validate(schemas, parts)

      # JP BIS Self-Billing Invoice
      when 'urn:peppol:pint:selfbilling-1@jp-1'
        schemas = %w(PINT-JP-selfbilling-1-shared.sch PINT-JP-selfbilling-1-aligned.sch)
        pint_schemas_to_validate(schemas, parts)

      # Statistics Reporting End Users
      when 'urn:fdc:peppol.eu:edec:trns:end-user-statistics-report:1.1'
        %w(peppol-end-user-statistics-reporting-1.1.4.sch)

      # Statistics Reporting Transactions
      when 'urn:fdc:peppol.eu:edec:trns:transaction-statistics-reporting:1.0'
        %w(peppol-transaction-statistics-reporting-1.0.4.sch)

      # Catalogue
      when 'urn:fdc:peppol.eu:poacc:trns:catalogue:3'
        %w(PEPPOLBIS-T19.sch)

      # Catalogue Response
      when 'urn:fdc:peppol.eu:poacc:trns:catalogue_response:3'
        %w(PEPPOLBIS-T58.sch)

      # Punch Out transaction 3.2
      when 'urn:fdc:peppol.eu:poacc:trns:punch_out:3'
        %w(PEPPOLBIS-T77.sch)

      # A-NZ PINT Invoice v1.0, A-NZ PINT CreditNote v1.0
      when 'urn:peppol:pint:billing-1@aunz-1'
        schemas = %w(PINT-billing-1-shared.sch PINT-AUNZ-billing-1-aligned.sch)
        pint_schemas_to_validate(schemas, parts)

      # A-NZ PINT Self-Billing Invoice v1.0, A-NZ PINT Self-Billing CreditNote v1.0
      when 'urn:peppol:pint:selfbilling-1@aunz-1'
        schemas = %w(PINT-AUNZ-selfbilling-1-shared.sch PINT-AUNZ-selfbilling-1-aligned.sch)
        pint_schemas_to_validate(schemas, parts)

      # SG PINT Invoice v1.0, SG PINT CreditNote v1.0
      when 'urn:peppol:pint:billing-1@sg-1'
        schemas = %w(PINT-billing-1-shared.sch PINT-SG-billing-1-aligned.sch)
        pint_schemas_to_validate(schemas, parts)

      # MY PINT Invoice v1.0
      when 'urn:peppol:pint:billing-1@my-1'
        schemas = %w(PINT-billing-1-shared.sch PINT-MY-billing-1-aligned.sch)
        pint_schemas_to_validate(schemas, parts)

      # Peppol France CIUS: EN16931 profile (CEN for UBL, EN16931 CII) plus BR-FR, as
      # the bare EN16931 URN above (#96235). XP Z12-014 §4.2.1 asks the issuing PA to
      # check the profile before the reform rules. No French guard, unlike the bare
      # URN: this URN is French by definition, so BR-FR always runs. The norm does not
      # map Peppol France URNs to schematrons; this mapping is our decision.
      when 'urn:cen.eu:en16931:2017#compliant#urn:peppol:france:billing:cius:1.0'
        if %w(Invoice CreditNote).include?(doc_nokogiri.root.name)
          ubl_profile_with_br_fr(%w(CEN-EN16931-UBL.sch), doc_nokogiri)
        else
          %w(EN16931-CII-validation-preprocessed.sch BR-FR-Flux2-Schematron-CII_V1.4.0.04.sch)
        end
      when 'urn:cen.eu:en16931:2017#conformant#urn:peppol:france:billing:Factur-X:1.0'
        %w(BR-FR-Flux2-Schematron-CII_V1.4.0.04.sch)
        # CDAR CrossDomainAcknowledgementAndResponse
      when ->(v) { v.start_with?('urn.cpro.gouv.fr:1p0:CDV') }
        %w(BR-FR-CDV-Schematron-CDAR_V1.4.0.04.sch)
      # AE PINT Invoice v1.0.4, AE PINT CreditNote v1.0.4
      when 'urn:peppol:pint:billing-1@ae-1'
        schemas = %w(PINT-AE-billing-1-shared.sch PINT-AE-billing-1-aligned.sch)
        pint_schemas_to_validate(schemas, parts)

      # SK Tax Data Document (TDD) - pxs:TaxData
      # The TDD release ships three artefacts: TDD copies of the CEN and Peppol EN16931 rules, whose
      # contexts sit under pxs:ReportedDocument, plus the TDD choreography rules. The generic UBL
      # CEN/PEPPOL schematrons do not apply: their contexts never match the pxs:TaxData wrapper.
      when 'urn:peppol:taxdata:sk-1'
        %w(Peppol-Slovak-Republic-TDD-CEN-EN16931-UBL.sch
           Peppol-Slovak-Republic-TDD-PEPPOL-EN16931-UBL.sch
           Peppol-Slovak-Republic-TDD.sch)

      # PPF Flux 1 e-invoicing extract (Profil de Base) — trajectoire DÉMARRAGE.
      # AIFE delivery v1.0 (Note de conception, 31/07/2026); files keep AIFE's own
      # filenames, whose _v0_2 suffix does not match the delivered version.
      when 'urn.cpro.gouv.fr:1p0:einvoicingextract#Base'
        %w(PPF_Flux1_UBL_1_8_DEMARRAGE_v0_2.sch)
      else
        profile_id = doc_nokogiri.xpath('//cbc:ProfileID', cbc: CBC).text

        if profile_id == 'reporting:1.0'
          # we dont have the sch, only the compiled files
          %w(ZATCA_E-invoice_20210819 CEN-EN16931-UBL-ZATCA)
        else
          raise StandardError.new("Unknown CustomizationID '#{customization_id}' and ProfileID '#{profile_id}'")
        end
      end
    end



    # Creates compiled xslt
    #
    # The glob names the directories holding standalone schematrons rather than recursing: cii/abstract,
    # cii/codelist and their siblings are fragments the preprocessed files already include, and compiling
    # one on its own yields nothing usable.
    def self.compile
      Dir.chdir('lib/sch/schemas/') do
        Dir["*.sch","*/*.sch","cii/preprocessed/*.sch","factur-x/*/*.sch","xrechnung/*/*/*.sch","PINT/*/*.sch"].each do |schematron_file|
          cache_xslt = "../compiled/#{File.basename(schematron_file)}.xslt"
          compiled_schematron = schematron_compile(schematron_file)
          File.write(cache_xslt, compiled_schematron)
        end
        # The Factur-X profiles look their code lists up at run time with
        # document('FACTUR-X_<profile>_codedb.xml'), resolved against the stylesheet's own directory, so
        # those companion files have to sit beside the compiled stylesheets and not only beside the sources.
        Dir["factur-x/*/*_codedb.xml"].each do |codedb|
          FileUtils.cp(codedb, "../compiled/#{File.basename(codedb)}")
        end
      end
    end

    # schematron-wrapper patch ################
    def self.schematron_compile(file_path)
      # process_includes does not work in /tmp. it needs access to included files
      temp_schematron = Schematron::XSLT2.execute_transform(Schematron::XSLT2::DSDL_INCLUDES_PATH, file_path)
      temp_schematron = Schematron::XSLT2.expand_abstract_patterns(temp_schematron)
      Schematron::XSLT2.create_stylesheet(temp_schematron)
    end

    private

    # Valid BT-23 process codes ("cadre de facturation") per BR-FR-08 V1.4 — the
    # French character of a Factur-X (ZUGFeRD and Peppol BIS never carry these).
    VALID_FR_PROCESS_CODES = %w(B1 S1 M1 B2 S2 M2 S3 B4 S4 M4 S5 S6 B7 S7 B8 S8 M8 B9 S9 M9)

    # Identifier schemes marking a party as French: 0225 (FRCTC electronic
    # address), 0002 (SIREN), 0009 (SIRET).
    FR_PARTY_SCHEMES = %w(0225 0002 0009)

    # Appends the BR-FR Flux 2 CII schematron when the CII is French: valid cadre
    # in BT-23 (any repeats, BR-FR-08 evaluates all), or both seller and buyer
    # French. Parties fallback prevents invalid BT-23 from disabling the very rule
    # (BR-FR-08) that rejects it (#90948). Seller-only French is insufficient
    # (FR→foreign is e-reporting).
    def add_br_fr_schematron_if_french(schematrons, doc_nokogiri)
      bt23_values = doc_nokogiri.xpath('/rsm:CrossIndustryInvoice/rsm:ExchangedDocumentContext/ram:BusinessProcessSpecifiedDocumentContextParameter/ram:ID',
                                       rsm: RSM, ram: RAM).map { |node| node.text.strip }
      return schematrons if (VALID_FR_PROCESS_CODES & bt23_values).empty? && !french_parties_cii?(doc_nokogiri)

      schematrons + %w(BR-FR-Flux2-Schematron-CII_V1.4.0.04.sch)
    end

    # UBL sibling of add_br_fr_schematron_if_french: same guard (cadre or French
    # parties), read the UBL way. Mirrors b2b_app's
    # DocumentType::UblFrProfileDetection#french?. Two-buyer Chorus case: see
    # ubl_profile_with_br_fr.
    #
    # @param schematrons [Array<String>] base profile schematrons
    # @param doc_nokogiri [Nokogiri::XML::Document]
    # @return [Array<String>]
    def add_br_fr_schematron_if_french_ubl(schematrons, doc_nokogiri)
      return schematrons if (VALID_FR_PROCESS_CODES & bt23_values_ubl(doc_nokogiri)).empty? && !french_parties_ubl?(doc_nokogiri)

      ubl_profile_with_br_fr(schematrons, doc_nokogiri)
    end

    # Adds BR-FR-Flux2 UBL to the base profile schematrons. When the buyer has more
    # than one PartyIdentification, the base is dropped instead: Chorus Pro B2G
    # addressing (SIRET 0009 + service code 0224, BT-46) is valid under BR-FR-Flux2
    # but fails the base CEN rule UBL-SR-16 (max one), which layering BR-FR on top
    # can never satisfy.
    # Shared by the bare-EN16931 UBL branch and the Peppol France CIUS UBL branch.
    #
    # @param schematrons [Array<String>] base profile schematrons
    # @param doc_nokogiri [Nokogiri::XML::Document]
    # @return [Array<String>] schematrons plus BR-FR-Flux2 UBL, or BR-FR-Flux2 UBL
    #   alone for the multi-PartyIdentification case
    def ubl_profile_with_br_fr(schematrons, doc_nokogiri)
      return %w(BR-FR-Flux2-Schematron-UBL_V1.4.0.04.sch) if buyer_party_identification_count(doc_nokogiri) > 1

      schematrons + %w(BR-FR-Flux2-Schematron-UBL_V1.4.0.04.sch)
    end

    # Whether both AccountingSupplierParty and AccountingCustomerParty are French
    # (see french_party?).
    # @return [Boolean]
    def french_parties_ubl?(doc_nokogiri)
      %w(AccountingSupplierParty AccountingCustomerParty).all? do |role|
        french_party?(doc_nokogiri.at_xpath("/*/cac:#{role}/cac:Party", cac: CAC),
                      'cac:PostalAddress/cac:Country/cbc:IdentificationCode',
                      'cbc:EndpointID | cac:PartyIdentification/cbc:ID | cac:PartyLegalEntity/cbc:CompanyID',
                      { cac: CAC, cbc: CBC })
      end
    end

    # CII sibling of french_parties_ubl?: SellerTradeParty and BuyerTradeParty.
    # @return [Boolean]
    def french_parties_cii?(doc_nokogiri)
      %w(SellerTradeParty BuyerTradeParty).all? do |role|
        french_party?(doc_nokogiri.at_xpath("/rsm:CrossIndustryInvoice/rsm:SupplyChainTradeTransaction/ram:ApplicableHeaderTradeAgreement/ram:#{role}",
                                            rsm: RSM, ram: RAM),
                      'ram:PostalTradeAddress/ram:CountryID',
                      'ram:URIUniversalCommunication/ram:URIID | ram:GlobalID | ram:SpecifiedLegalOrganization/ram:ID',
                      { ram: RAM })
      end
    end

    # Whether party is French: postal country FR or any identifier scheme in
    # FR_PARTY_SCHEMES. Monaco excluded pending real case.
    # @param party [Nokogiri::XML::Node, nil]
    # @param country_xpath [String] relative to party
    # @param id_xpath [String] relative to party, union of identifier nodes with @schemeID
    # @param namespaces [Hash]
    # @return [Boolean]
    def french_party?(party, country_xpath, id_xpath, namespaces)
      return false unless party

      party.at_xpath(country_xpath, namespaces)&.text&.strip == 'FR' ||
        party.xpath(id_xpath, namespaces).any? { |node| FR_PARTY_SCHEMES.include?(node['schemeID']) }
    end

    # @return [Integer] number of buyer cac:PartyIdentification/cbc:ID elements (BT-46)
    def buyer_party_identification_count(doc_nokogiri)
      doc_nokogiri.xpath('/*/cac:AccountingCustomerParty/cac:Party/cac:PartyIdentification/cbc:ID',
                          cac: CAC, cbc: CBC).size
    end

    # BT-23 ("Cadre de Facturation") from ProfileID (AFNOR) or from an
    # AdditionalDocumentReference tagged CADRE_DE_FACTURATION (Peppol BIS).
    def bt23_values_ubl(doc_nokogiri)
      values = doc_nokogiri.xpath('/*/cbc:ProfileID', cbc: CBC).map { |node| node.text.strip }
      cadre = doc_nokogiri.xpath('//cac:AdditionalDocumentReference', cac: CAC).find do |node|
        node.at_xpath('cbc:DocumentDescription', cbc: CBC)&.text&.strip == 'CADRE_DE_FACTURATION'
      end&.at_xpath('cbc:ID', cbc: CBC)&.text&.strip
      values << cadre if cadre
      values
    end

    # Saxon refuses any DOCTYPE (Schematron::XSLT2::REFUSE_DOCTYPE, #104838), but only with an empty
    # output. This check runs first to give the caller a clear error. internal_subset is the parser's
    # answer, so it also sees a DOCTYPE in UTF-16, where a regex on the bytes would not. Parsing loads
    # nothing external. A Nokogiri document is checked as it is: its to_s, which Saxon receives, keeps
    # the DOCTYPE.
    def doctype?(doc)
      doc = Nokogiri::XML(doc) { |c| c.huge } unless doc.is_a?(Nokogiri::XML::Document)
      !doc.internal_subset.nil?
    end

    def xslt_path(name)
      File.expand_path("../compiled/#{name}.xslt", __FILE__)
    end

    # schemas should be in order of the customization_id wildcard
    # e.g urn:peppol:pint:billing-1@jp-1
    #   billing-1 - PINT-billing-1-shared.sch
    #   @jp-1 - PINT-JP-billing-1-aligned.sch
    #   [PINT-billing-1-shared.sch PINT-JP-billing-1-aligned.sch]
    def pint_schemas_to_validate(schemas, parts)
      # if parts is not given all parts will be validated
      parts ||= schemas.length - 1
      to_validate = []
      schemas.each_with_index do |sch, i|
        if i <= parts
          to_validate << sch
        end
      end
      to_validate
    end
  end
end
