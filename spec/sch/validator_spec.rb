require 'sch/validator'

RSpec.describe Sch::Validator do

  include Sch::Validator

  it 'validates spec files' do
    Dir["spec/files/sch/**/*.xml"].each do |filename|
      next if filename =~ /wrong/
      doc=File.read(filename) rescue next
      result = sch_validate(doc)
      expect(result).to eq([[],[]]), "Error validating fixture #{filename}: #{result}"
    end
  end

  it 'validates wrong spec files' do
    Dir["spec/files/sch/**/*-wrong.xml"].each do |filename|
      doc=File.read(filename) rescue next
      result = sch_validate(doc)
      expect(result).to_not eq([[],[]]), "Didn't found errors in fixture #{filename}: #{result}"
    end
  end

  # EXTENDED-CTC-FR-UBL.sch (#89461 F6) not in sweep; needs explicit zero-error check (CII covered).
  it 'validates the UBL EXTENDED-CTC-FR fixtures clean with the FNFE profile schematron' do
    ['spec/files/xsd/ubl-invoice-fr-extended-ctc-dot.xml',
     'spec/files/xsd/ubl-invoice-fr-extended-ctc-colon.xml'].each do |filename|
      result = sch_validate(File.read(filename))
      expect(result).to eq([[], []]), "Error validating fixture #{filename}: #{result}"
    end
  end

  # The FNFE Factur-X profile schematrons put no flag on their asserts, and ResultHandler kept only the
  # flagged ones, so a broken rule reached nobody: MINIMUM, BASIC WL and EXTENDED reported every document
  # as valid. The break here is 10 cents on a 5-line invoice, clear of the 0,01-per-line tolerance that
  # BR-FXEXT-CO-15 allows.
  it 'reports an unflagged failed-assert as an error' do
    doc = File.read('spec/files/sch/factur-x/fnfe-extended-total-wrong.xml')

    errors, warnings = sch_validate(doc)

    expect(errors).to include(/\AERROR: \[BR-FXEXT-CO-15\]/)
    expect(warnings).to be_empty
  end

  # Each Factur-X profile reads its code lists from FACTUR-X_<profile>_codedb.xml with document(), resolved
  # against the stylesheet's own directory. Validating from a copy in /tmp returns nothing for every one of
  # those lookups, so each coded value fails its assert ("Value of 'ram:TypeCode' is not allowed") on
  # documents that are perfectly valid. These three are FNFE's own conformance examples plus our MINIMUM
  # fixture, and all of them carry coded values.
  it 'resolves the Factur-X code lists rather than rejecting every coded value' do
    ['spec/files/sch/factur-x/fnfe-extended-uc13.xml',
     'spec/files/sch/factur-x/fnfe-basic-wl-f20260023.xml',
     'spec/files/sch/factur-x/factur-x-minimum.xml'].each do |filename|
      errors, = sch_validate(File.read(filename))

      expect(errors).to be_empty, "Error validating fixture #{filename}: #{errors}"
    end
  end

  it 'rejects on a CDAR an MDT-91 invoice type code outside BR-FR-04' do
    doc = File.read('spec/files/sch/cdar/cdar_1_deposee.xml')
      .sub('<ram:TypeCode>380</ram:TypeCode>', '<ram:TypeCode>999</ram:TypeCode>')

    errors, = sch_validate(doc)

    expect(errors).to include(/\AFATAL: \[BR-FR-04_MDT-91\]/)
  end

  it 'raises ValidationError for an invalid CIUS pt' do
    doc=File.read('spec/files/sch/invoice-cius-pt-wrong.xml')
    expect { sch_validate!(doc) }.to raise_error(Sch::Validator::ValidationError, /FATAL: .*BR-CIUS-PT-18/)
  end

  it 'raises ValidationError for an invalid XML' do
    doc=File.read('spec/files/sch/invoice-se-wrong.xml')
    expect { sch_validate!(doc) }.to raise_error(Sch::Validator::ValidationError, /FATAL: .*BR-S-08/)
  end

  it 'raises ValidationError in for SE-R-003' do
    doc=File.read('spec/files/sch/invoice-se-wrong-identifier.xml')
    expect { sch_validate!(doc) }.to raise_error(Sch::Validator::ValidationError, /FATAL: .*SE-R-003/)
  end

  it 'raises ValidationError for an invalid JP Standard Invoice' do
    doc=File.read('spec/files/sch/jp-pint-invoice-ubl-wrong.xml')
    expect { sch_validate!(doc) }.to raise_error(Sch::Validator::ValidationError, /FATAL: .*aligned-ibrp-cl-01-jp/)
  end

  it 'raises ValidationError for an invalid JP NTR Invoice' do
    doc=File.read('spec/files/sch/jp-pint-ntr-invoice-ubl-wrong.xml')
    expect { sch_validate!(doc) }.to raise_error(Sch::Validator::ValidationError, /FATAL: .*aligned-ibr-jp-04-ntr/)
  end

  it 'raises ValidationError for an invalid ZATCA Invoice' do
    doc=File.read('spec/files/sch/zatca-ubl-tax-invoice-wrong.xml')
    expect { sch_validate!(doc) }.to raise_error(Sch::Validator::ValidationError, /ERROR: .*BR-KSA-40/)
  end

  it 'raises ValidationError for an invalid SK TDD (TaxDataTypeCode not in code list)' do
    doc=File.read('spec/files/sch/sk-tdd-wrong.xml')
    expect { sch_validate!(doc) }.to raise_error(Sch::Validator::ValidationError, /FATAL: .*ibr-tdd-06/)
  end

  # One fixture per schematron of the SK TDD set: TDD choreography, CEN EN 16931 and Peppol EN 16931.
  it 'raises ValidationError for a SK TDD issue time without time zone' do
    doc=File.read('spec/files/sch/sk_tdd/issue-time-without-timezone-wrong.xml')
    expect { sch_validate!(doc) }.to raise_error(Sch::Validator::ValidationError, /FATAL: .*ibr-tdd-05/)
  end

  it 'raises ValidationError for a SK TDD exempt VAT breakdown without exemption reason' do
    doc=File.read('spec/files/sch/sk_tdd/vat-category-E-without-exemption-reason-wrong.xml')
    expect { sch_validate!(doc) }.to raise_error(Sch::Validator::ValidationError, /FATAL: .*BR-E-10/)
  end

  it 'raises ValidationError for a SK TDD reporting party with an invalid GLN' do
    doc=File.read('spec/files/sch/sk_tdd/reporting-party-invalid-gln-wrong.xml')
    expect { sch_validate!(doc) }.to raise_error(Sch::Validator::ValidationError, /FATAL: .*PEPPOL-COMMON-R040/)
  end

  it 'raises ValidationError for a negative Peppol MLS without any issue' do
    doc=File.read('spec/files/sch/mls/mls-re-without-issue-wrong.xml')
    expect { sch_validate!(doc) }.to raise_error(Sch::Validator::ValidationError, /FATAL: .*SCH-MLS-23/)
  end

  # Peppol France URNs ran BR-FR only, so these passed and the receiver rejected them
  # hours later (C3). Must fail on the profile rule (#96235).
  {
    'ubl-cius-bt107-wrong.xml' => 'BR-CO-11',
    'cii-cius-bt107-wrong.xml' => 'BR-CO-11',
    'ubl-extended-bt107-wrong.xml' => 'BR-FREXT-CO-11',
    'cii-extended-bt107-wrong.xml' => 'BR-FREXT-CO-11'
  }.each do |fixture, rule|
    it "raises ValidationError on #{rule} for the Peppol France #{fixture}" do
      doc = File.read("spec/files/sch/peppol-fr/#{fixture}")
      expect { sch_validate!(doc) }.to raise_error(Sch::Validator::ValidationError, /^FATAL: \[#{rule}\]/)
    end
  end

  # V1.4.0 turns the whole BR-FR Flux 2 rule set fatal; under V1.3.1 this same document
  # produced a warning only, so we passed invoices that receivers went on to reject (#89917).
  it 'raises ValidationError for a CIUS-FR UBL invoice repeating a BT-21 note subject code' do
    doc=File.read('spec/files/sch/invoice-ubl-cius-fr-notes-wrong.xml')
    expect { sch_validate!(doc) }.to raise_error(Sch::Validator::ValidationError, /FATAL: .*BR-FR-06\/BT-21/)
  end

  it 'raises ValidationError for a FR→FR UBL invoice whose BT-23 is not a cadre code' do
    doc=File.read('spec/files/xsd/ubl-invoice-fr-en16931-bt23-composite.xml')
    expect { sch_validate!(doc) }.to raise_error(Sch::Validator::ValidationError, /FATAL: .*BR-FR-08\/BT-23/)
  end

  # G1.24 admits French rates only, no exception for foreign suppliers.
  it 'raises ValidationError for an F10 report carrying a non-French VAT rate' do
    doc=File.read('spec/files/sch/f10/f10-report-bi2b-foreign-rate-wrong.xml')
    expect { sch_validate!(doc) }.to raise_error(Sch::Validator::ValidationError, /FATAL: .*G1\.24/)
  end

  it 'raises ValidationError for an F10 report with an unknown transmission type' do
    doc=File.read('spec/files/sch/f10/f10-report-transactions-wrong.xml')
    expect { sch_validate!(doc) }.to raise_error(Sch::Validator::ValidationError, /FATAL: .*G8\.01/)
  end

  # Annexe 7 v1.9: TT-95/TT-99 use G7.07 (signed amount), not G1.16 (unsigned price) (#95372).
  it 'does not raise for an F10 payments report with negative 10.2 and 10.4 amounts' do
    doc=File.read('spec/files/sch/f10/f10-report-payments-negative.xml')
    expect { sch_validate!(doc) }.not_to raise_error
  end

  it 'raises ValidationError for an F10 payment amount with more than 6 decimals' do
    doc=File.read('spec/files/sch/f10/f10-report-payments-negative-decimals-wrong.xml')
    expect { sch_validate!(doc) }.to raise_error(Sch::Validator::ValidationError, /FATAL: .*G7\.07.*6 décimales/)
  end

  # G7.07 counts the minus sign among the 19 positions.
  it 'raises ValidationError for a negative F10 payment amount over 19 positions' do
    doc=File.read('spec/files/sch/f10/f10-report-payments-negative-length-wrong.xml')
    expect { sch_validate!(doc) }.to raise_error(Sch::Validator::ValidationError, /FATAL: .*G7\.07.*19 positions/)
  end

  it 'raises ValidationError for an F10 payment amount with a plus sign' do
    doc=File.read('spec/files/sch/f10/f10-report-payments-plus-sign-wrong.xml')
    expect { sch_validate!(doc) }.to raise_error(Sch::Validator::ValidationError, /FATAL: .*G7\.07/)
  end

  # Annexe 7 v1.9: invoice and line periods (TT-42/TT-43, TT-65/TT-66) follow G6.20, which accepts a one-day period.
  it 'does not raise for an F10 invoice period starting and ending the same day' do
    doc=File.read('spec/files/sch/f10/f10-report-transactions-period-same-day.xml')
    expect { sch_validate!(doc) }.not_to raise_error
  end

  it 'raises ValidationError for an F10 invoice period ending before it starts' do
    doc=File.read('spec/files/sch/f10/f10-report-transactions-period-reversed-wrong.xml')
    expect { sch_validate!(doc) }.to raise_error(Sch::Validator::ValidationError, /FATAL: .*G6\.20/)
  end

  it 'does not raise for an F10 line period starting and ending the same day' do
    doc=File.read('spec/files/sch/f10/f10-report-transactions-line-period-same-day.xml')
    expect { sch_validate!(doc) }.not_to raise_error
  end

  it 'raises ValidationError for an F10 line period ending before it starts' do
    doc=File.read('spec/files/sch/f10/f10-report-transactions-line-period-reversed-wrong.xml')
    expect { sch_validate!(doc) }.to raise_error(Sch::Validator::ValidationError, /FATAL: .*G6\.20.*ligne/)
  end

  # The transmission period (TT-89/TT-90) stays under G6.25.
  it 'raises ValidationError for an F10 payments period starting and ending the same day' do
    doc=File.read('spec/files/sch/f10/f10-report-payments-period-same-day-wrong.xml')
    expect { sch_validate!(doc) }.to raise_error(Sch::Validator::ValidationError, /FATAL: .*G6\.25/)
  end

  it 'raises ValidationError for an F10 line with a negative unit price' do
    doc=File.read('spec/files/sch/f10/f10-report-transactions-price-negative-wrong.xml')
    expect { sch_validate!(doc) }.to raise_error(Sch::Validator::ValidationError, /FATAL: .*G1\.16.*sans signe négatif/)
  end

  it 'raises ValidationError for a non-EUR F10 invoice whose total excluding VAT misses its bases' do
    doc=File.read('spec/files/sch/f10/f10-report-transactions-usd-total-wrong.xml')
    expect { sch_validate!(doc) }.to raise_error(Sch::Validator::ValidationError, /FATAL: .*G1\.53.*hors taxe/)
  end

  it 'raises ValidationError for an F1 extract identifying a party without SIREN' do
    doc=File.read('spec/files/sch/f1/f1-extract-scheme-wrong.xml')
    expect { sch_validate!(doc) }.to raise_error(Sch::Validator::ValidationError, /FATAL: .*G1\.63/)
  end

  it 'raises ValidationError for an F1 extract with a rate outside the French legal list' do
    doc=File.read('spec/files/sch/f1/f1-extract-vat-rate-wrong.xml')
    expect { sch_validate!(doc) }.to raise_error(Sch::Validator::ValidationError, /FATAL: .*G1\.24/)
  end

  it 'raises ValidationError for an F1 extract with an exempt breakdown missing its code' do
    doc=File.read('spec/files/sch/f1/f1-extract-exempt-wrong.xml')
    expect { sch_validate!(doc) }.to raise_error(Sch::Validator::ValidationError, /FATAL: .*G1\.41/)
  end

  it 'does not raise for a valid AE PINT Invoice' do
    doc=File.read('spec/files/sch/PINT_AE_invoice.xml')
    expect { sch_validate!(doc) }.not_to raise_error
  end

  it 'raises ValidationError for an AE PINT Invoice missing UUID' do
    doc=File.read('spec/files/sch/PINT_AE_invoice-wrong.xml')
    expect { sch_validate!(doc) }.to raise_error(Sch::Validator::ValidationError, /FATAL: .*ibr-193-ae/)
  end

  context 'AE PINT document type code (ibr-cl-01)' do
    it 'rejects an invoice type code that UNTDID 1001 allows but AE does not' do
      doc = File.read('spec/files/sch/PINT_AE_invoice.xml')
        .sub('<cbc:InvoiceTypeCode>380</cbc:InvoiceTypeCode>', '<cbc:InvoiceTypeCode>388</cbc:InvoiceTypeCode>')

      errors, = sch_validate(doc)
      expect(errors.join("\n")).to include('ibr-cl-01')
    end

    it 'accepts an out-of-scope commercial invoice (480)' do
      errors, = sch_validate(File.read('spec/files/sch/PINT_AE_commercial_invoice-480.xml'))
      expect(errors).to be_empty
    end

    it 'accepts an out-of-scope credit note type code (81)' do
      errors, = sch_validate(File.read('spec/files/sch/PINT_AE_credit_note-81.xml'))
      expect(errors).to be_empty
    end
  end

  it 'does not raises ValidationError for an invalid JP Standard Invoice with only_shared validation' do
    doc=File.read('spec/files/sch/jp-pint-invoice-ubl-wrong.xml')
    expect { sch_validate!(doc, 0) }.to_not raise_error
  end

  context 'check choose correct schematrons' do
    files = {
      'spec/files/sch/factur-x/factur-x-minimum.xml' => ['FACTUR-X_MINIMUM_V1.0.sch'],
      'spec/files/sch/factur-x/factur-x-basic.xml' => ['EN16931-CII-validation-preprocessed.sch'],
      # FR→FR BASIC WL with Chorus Pro BT-23 "A1": French by parties (#90948), so BR-FR runs and
      # BR-FR-08 rejects A1 (not a cadre code).
      'spec/files/sch/factur-x/factur-x-basic-wl-wrong.xml' =>
        ['FACTUR-X_BASIC-WL_V1.09.2.sch', 'BR-FR-Flux2-Schematron-CII_V1.4.0.04.sch'],
      'spec/files/sch/factur-x/factur-x-en16931.xml' => ['EN16931-CII-validation-preprocessed.sch'],
      'spec/files/sch/factur-x/factur-x-extended.xml' => ['FACTUR-X_EXTENDED_V1.09.2.sch'],
      # Factur-X France (#72838): a French BT-23 process code adds BR-FR to the
      # mandatory-set profiles; BASIC, outside that set, keeps only its own schematron.
      'spec/files/sch/factur-x/factur-x-fr-en16931.xml' =>
        ['EN16931-CII-validation-preprocessed.sch', 'BR-FR-Flux2-Schematron-CII_V1.4.0.04.sch'],
      'spec/files/sch/factur-x/factur-x-fr-extended.xml' =>
        ['FACTUR-X_EXTENDED_V1.09.2.sch', 'BR-FR-Flux2-Schematron-CII_V1.4.0.04.sch'],
      'spec/files/sch/factur-x/factur-x-fr-basic-wl.xml' =>
        ['FACTUR-X_BASIC-WL_V1.09.2.sch', 'BR-FR-Flux2-Schematron-CII_V1.4.0.04.sch'],
      'spec/files/sch/factur-x/factur-x-fr-basic.xml' => ['EN16931-CII-validation-preprocessed.sch'],
      'spec/files/sch/factur-x/factur-x-fr-extended-ctc-dot.xml' =>
        ['EXTENDED-CTC-FR-CII.sch', 'BR-FR-Flux2-Schematron-CII_V1.4.0.04.sch'],
      'spec/files/sch/factur-x/factur-x-fr-extended-ctc-colon.xml' =>
        ['EXTENDED-CTC-FR-CII.sch', 'BR-FR-Flux2-Schematron-CII_V1.4.0.04.sch'],
      'spec/files/sch/cii/xrechnung-cii_3.0-wrong.xml' => ['EN16931-CII-validation.sch', 'XRechnung-CII-validation_3.0.sch'],
      'spec/files/sch/cii/xrechnung-cii_2.3-wrong.xml' => ['EN16931-CII-validation.sch', 'XRechnung-CII-validation_2.3.sch'],
      'spec/files/sch/cii/xrechnung-cii_2.2.xml' => ['EN16931-CII-validation.sch', 'XRechnung-CII-validation_2.2.sch'],
      'spec/files/sch/cii/xrechnung-cii_2.1.xml' => ['EN16931-CII-validation.sch', 'XRechnung-CII-validation_2.1.sch'],
      'spec/files/sch/cii/xrechnung-cii_2.0.xml' => ['EN16931-CII-validation.sch', 'XRechnung-CII-validation_2.0.sch'],
      'spec/files/sch/xrechnung-ubl_3.0-credit-note.xml' => ['CEN-EN16931-UBL.sch','XRechnung-UBL-validation_3.0.sch'],
      'spec/files/sch/xrechnung-ubl_3.0.xml' => ['CEN-EN16931-UBL.sch','XRechnung-UBL-validation_3.0.sch'],
      'spec/files/sch/xrechnung-ubl_2.3.xml' => ['CEN-EN16931-UBL.sch','XRechnung-UBL-validation_2.3.sch'],
      'spec/files/sch/xrechnung-ubl_2.3-credit-note.xml' => ['CEN-EN16931-UBL.sch','XRechnung-UBL-validation_2.3.sch'],
      'spec/files/sch/xrechnung-ubl_2.2.xml' => ['CEN-EN16931-UBL.sch','XRechnung-UBL-validation-Invoice_2.2.sch'],
      'spec/files/sch/xrechnung-ubl_2.2-credit-note.xml' => ['CEN-EN16931-UBL.sch','XRechnung-UBL-validation-CreditNote_2.2.sch'],
      'spec/files/xsd/peppol-selfbilling-base.xml' => ['CEN-EN16931-UBL.sch', 'PEPPOL-EN16931-UBL-SB.sch'],
      'spec/files/xsd/peppol-selfbilling-creditnote.xml' => ['CEN-EN16931-UBL.sch', 'PEPPOL-EN16931-UBL-SB.sch'],
      'spec/files/sch/invoice-se-wrong-identifier.xml' => ['CEN-EN16931-UBL.sch', 'PEPPOL-EN16931-UBL.sch'],
      'spec/files/sch/invoice-ubl-cius-fr.xml' => ['CEN-EN16931-UBL.sch', 'BR-FR-Flux2-Schematron-UBL_V1.4.0.04.sch'],
      # Despite its name, this fixture carries the Peppol France Extended URN.
      'spec/files/sch/invoice-cii-cius-fr.xml' => ['EXTENDED-CTC-FR-CII.sch', 'BR-FR-Flux2-Schematron-CII_V1.4.0.04.sch'],
      'spec/files/sch/peppol-fr/cii-cius.xml' =>
        ['EN16931-CII-validation-preprocessed.sch', 'BR-FR-Flux2-Schematron-CII_V1.4.0.04.sch'],
      'spec/files/sch/peppol-fr/ubl-extended.xml' => ['EXTENDED-CTC-FR-UBL.sch', 'BR-FR-Flux2-Schematron-UBL_V1.4.0.04.sch'],
      # Same Chorus Pro exception as the bare-EN16931 B2G fixture above: two BT-46 drop
      # CEN (UBL-SR-16) (#96235).
      'spec/files/sch/peppol-fr/ubl-cius-b2g-dual-identifier.xml' => ['BR-FR-Flux2-Schematron-UBL_V1.4.0.04.sch'],
      # Bare EN16931 / extended-ctc-fr BT-24 reaching a UBL root (#89461's
      # UblFrProfileDetection is the first code path that makes this happen from
      # real UBL) must resolve UBL schematrons, not silently fall back to CII ones.
      'spec/files/xsd/ubl-invoice-fr-en16931.xml' => ['CEN-EN16931-UBL.sch', 'BR-FR-Flux2-Schematron-UBL_V1.4.0.04.sch'],
      # Non-cadre BT-23 between French parties is still French (#90948): BR-FR applies and BR-FR-08
      # evaluates the BT-23.
      'spec/files/xsd/ubl-invoice-fr-en16931-generic.xml' => ['CEN-EN16931-UBL.sch', 'BR-FR-Flux2-Schematron-UBL_V1.4.0.04.sch'],
      # #90948: BR-FR applies when BT-23 is a valid cadre OR both seller and buyer are French (country FR
      # or scheme 0225/0002/0009). FR→foreign is e-reporting (flux 10.1), excluded from BR-FR.
      'spec/files/xsd/ubl-invoice-fr-en16931-bt23-composite.xml' => ['CEN-EN16931-UBL.sch', 'BR-FR-Flux2-Schematron-UBL_V1.4.0.04.sch'],
      'spec/files/xsd/ubl-invoice-fr-en16931-foreign-buyer.xml' => ['CEN-EN16931-UBL.sch', 'BR-FR-Flux2-Schematron-UBL_V1.4.0.04.sch'],
      'spec/files/xsd/ubl-invoice-fr-en16931-bt23-composite-foreign-buyer.xml' => ['CEN-EN16931-UBL.sch'],
      'spec/files/xsd/ubl-invoice-fr-en16931-bt23-composite-buyer-0225.xml' => ['CEN-EN16931-UBL.sch', 'BR-FR-Flux2-Schematron-UBL_V1.4.0.04.sch'],
      'spec/files/xsd/factur-x/factur-x-fr-en16931-bt23-composite.xml' =>
        ['EN16931-CII-validation-preprocessed.sch', 'BR-FR-Flux2-Schematron-CII_V1.4.0.04.sch'],
      'spec/files/xsd/factur-x/factur-x-fr-en16931-foreign-buyer.xml' =>
        ['EN16931-CII-validation-preprocessed.sch', 'BR-FR-Flux2-Schematron-CII_V1.4.0.04.sch'],
      'spec/files/xsd/factur-x/factur-x-fr-en16931-bt23-composite-foreign-buyer.xml' => ['EN16931-CII-validation-preprocessed.sch'],
      # Chorus Pro B2G addressing legitimately carries two buyer PartyIdentification
      # elements (SIRET 0009 + code service 0224, BT-46) — valid under BR-FR-Flux2 but
      # fatal under the base CEN rule UBL-SR-16 (max one). Drop CEN-EN16931-UBL.sch
      # rather than layering BR-FR on top of a rule it can never satisfy.
      'spec/files/xsd/ubl-invoice-fr-en16931-b2g-dual-identifier.xml' => ['BR-FR-Flux2-Schematron-UBL_V1.4.0.04.sch'],
      'spec/files/xsd/ubl-invoice-fr-extended-ctc-dot.xml' =>
        ['EXTENDED-CTC-FR-UBL.sch', 'BR-FR-Flux2-Schematron-UBL_V1.4.0.04.sch'],
      'spec/files/xsd/ubl-invoice-fr-extended-ctc-colon.xml' =>
        ['EXTENDED-CTC-FR-UBL.sch', 'BR-FR-Flux2-Schematron-UBL_V1.4.0.04.sch'],
      # Pre-existing gap: the Peppol-URN CIUS/Extended branch only checked
      # root.name == 'Invoice', so a CreditNote fell through to the CII file.
      'spec/files/xsd/ubl-credit-note-fr-cius.xml' => ['CEN-EN16931-UBL.sch', 'BR-FR-Flux2-Schematron-UBL_V1.4.0.04.sch'],
      'spec/files/sch/cdar/cdar_1_deposee.xml' => ['BR-FR-CDV-Schematron-CDAR_V1.4.0.04.sch'],
      'spec/files/sch/f10/f10-report-transactions.xml' => ['BR-FR-Flux10-Schematron_V1.0.sch'],
      'spec/files/sch/f10/f10-report-payments.xml' => ['BR-FR-Flux10-Schematron_V1.0.sch'],
      'spec/files/sch/f10/f10-report-payments-negative.xml' => ['BR-FR-Flux10-Schematron_V1.0.sch'],
      'spec/files/sch/f10/f10-report-transactions-period-same-day.xml' => ['BR-FR-Flux10-Schematron_V1.0.sch'],
      'spec/files/sch/f10/f10-report-transactions-line-period-same-day.xml' => ['BR-FR-Flux10-Schematron_V1.0.sch'],
      'spec/files/sch/f10/f10-report-bi2b-foreign-rate-wrong.xml' => ['BR-FR-Flux10-Schematron_V1.0.sch'],
      'spec/files/sch/f1/f1-extract-invoice.xml' => ['PPF_Flux1_UBL_1_8_DEMARRAGE_v0_2.sch'],
      'spec/files/sch/f1/f1-extract-creditnote.xml' => ['PPF_Flux1_UBL_1_8_DEMARRAGE_v0_2.sch'],
      # Non-EUR F1 resolves too — the patched G1.53 validates it instead of crashing.
      'spec/files/f1/f1-extract-foreign-currency.xml' => ['PPF_Flux1_UBL_1_8_DEMARRAGE_v0_2.sch'],
      'spec/files/sch/PINT_AE_invoice.xml' => ['PINT-AE-billing-1-shared.sch', 'PINT-AE-billing-1-aligned.sch'],
      'spec/files/sch/sk-tdd.xml' => ['Peppol-Slovak-Republic-TDD-CEN-EN16931-UBL.sch',
                                      'Peppol-Slovak-Republic-TDD-PEPPOL-EN16931-UBL.sch',
                                      'Peppol-Slovak-Republic-TDD.sch'],
      'spec/files/sch/mls/MessageLevelStatus_Example_AP.xml' => ['peppol-mls-1.0.1.sch'],
      # RE3 indents its CustomizationID, which the dispatch strips.
      'spec/files/sch/mls/MessageLevelStatus_Example_RE3.xml' => ['peppol-mls-1.0.1.sch'],
      'spec/files/sch/SG_order_balance.xml' => ['SGBIS-TOB.sch'],
    }
    files.each do |file_path, schematrons|
      it "#{file_path} checks with #{schematrons}" do
        expect(schematrons(File.read(file_path), nil)).to eq(schematrons)
      end
    end
  end
end
