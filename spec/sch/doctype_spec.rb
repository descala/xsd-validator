require 'sch/validator'
require 'socket'
require 'tempfile'

# A DOCTYPE lets Saxon read local files and make network requests with the app's permissions
# (XXE/SSRF, CWE-611). Every DOCTYPE is refused (#104838). Everything here runs against a real
# Saxon and a listener on 127.0.0.1: nothing leaves the machine.
RSpec.describe 'DOCTYPE refusal (#104838)' do
  # Counts TCP connections on a free loopback port and answers each with an entity declaration,
  # so an unprotected Saxon gets its DTD at once instead of waiting.
  def with_listener
    server = TCPServer.new('127.0.0.1', 0)
    hits = []
    thread = Thread.new do
      loop do
        client = server.accept
        hits << client.gets
        client.write("HTTP/1.0 200 OK\r\nContent-Type: text/plain\r\n\r\n<!ENTITY remote \"x\">")
        client.close
      end
    end
    yield "http://127.0.0.1:#{server.addr[1]}", hits
  ensure
    thread&.kill
    server&.close
  end

  # Saxon itself must refuse the DOCTYPE, whatever Sch::Validator checks before it.
  # execute_transform is called directly so the Ruby check cannot hide a gap in Saxon.
  describe 'Schematron::XSLT2.execute_transform' do
    def transform(xml)
      xsl = Tempfile.new(['echo', '.xsl'])
      xsl.write(<<~XSL)
        <xsl:stylesheet version="2.0" xmlns:xsl="http://www.w3.org/1999/XSL/Transform"><xsl:output method="text"/>
        <xsl:template match="/">OUT[<xsl:value-of select="."/>]</xsl:template></xsl:stylesheet>
      XSL
      xsl.close
      src = Tempfile.new(['src', '.xml'])
      src.binmode
      src.write(xml)
      src.close
      Schematron::XSLT2.execute_transform(xsl.path, src.path)
    ensure
      xsl&.unlink
      src&.unlink
    end

    [nil, '1'].each do |saxon_c|
      context "with #{saxon_c ? 'SaxonC' : 'Java Saxon'}" do
        around do |example|
          old = ENV['XSD_VALIDATOR_C']
          saxon_c ? ENV['XSD_VALIDATOR_C'] = saxon_c : ENV.delete('XSD_VALIDATOR_C')
          example.run
        ensure
          old ? ENV['XSD_VALIDATOR_C'] = old : ENV.delete('XSD_VALIDATOR_C')
        end

        it 'still transforms a document without DOCTYPE' do
          expect(transform('<r>plain</r>')).to eq('OUT[plain]')
        end

        it 'does not read a local file named by an external entity' do
          canary = Tempfile.new('canary')
          canary.write('CANARY-104838')
          canary.close
          out = transform(%(<!DOCTYPE r [ <!ENTITY x SYSTEM "file://#{canary.path}"> ]><r>&x;</r>))
          expect(out).to eq('')
        ensure
          canary&.unlink
        end

        it 'does not fetch an external DTD' do
          with_listener do |url, hits|
            transform(%(<!DOCTYPE r SYSTEM "#{url}/x.dtd"><r>plain</r>))
            expect(hits).to be_empty
          end
        end

        it 'does not fetch an external parameter entity' do
          with_listener do |url, hits|
            transform(%(<!DOCTYPE r [ <!ENTITY % p SYSTEM "#{url}/p.dtd"> %p; ]><r>plain</r>))
            expect(hits).to be_empty
          end
        end

        it 'refuses a DOCTYPE with only an internal subset' do
          expect(transform('<!DOCTYPE r [ <!ENTITY a "b"> ]><r>&a;</r>')).to eq('')
        end
      end
    end
  end

  # Saxon's refusal gives an empty output and no reason. Sch::Validator answers first with an error
  # b2b_app can read: it takes the code after "FATAL:" and the text between "]" and "{".
  describe Sch::Validator do
    include Sch::Validator

    let(:fixture) { File.read('spec/files/sch/factur-x/factur-x-extended.xml') }
    let(:message) { 'FATAL: [B2B-DOCTYPE] The document has a DOCTYPE declaration, which is not allowed {"id"=>"B2B-DOCTYPE", "flag"=>"fatal"}' }

    def with_doctype(xml, doctype)
      xml.sub(/\A(<\?xml[^>]*\?>)?/) { "#{$1}\n#{doctype}\n" }
    end

    describe '#sch_validate' do
      it 'returns the refusal as an error and makes no request' do
        with_listener do |url, hits|
          doc = with_doctype(fixture, %(<!DOCTYPE x SYSTEM "#{url}/x.dtd">))
          expect(sch_validate(doc)).to eq([[message], []])
          expect(hits).to be_empty
        end
      end

      it 'refuses a Nokogiri document that keeps its DOCTYPE' do
        doc = Nokogiri::XML(with_doctype(fixture, '<!DOCTYPE x [ <!ENTITY a "b"> ]>')) { |c| c.huge }
        expect(sch_validate(doc)).to eq([[message], []])
      end

      it 'refuses a UTF-16 document' do
        xml = %(<?xml version="1.0" encoding="UTF-16"?><!DOCTYPE r SYSTEM "http://127.0.0.1:1/x.dtd"><r/>)
        doc = ("\uFEFF" + xml).encode('UTF-16LE').b
        expect(sch_validate(doc)).to eq([[message], []])
      end

      it 'refuses before looking for the schematrons of an unknown CustomizationID' do
        doc = <<~XML
          <!DOCTYPE Invoice>
          <Invoice xmlns="urn:oasis:names:specification:ubl:schema:xsd:Invoice-2"
                   xmlns:cbc="#{Sch::Validator::CBC}"><cbc:CustomizationID>unknown</cbc:CustomizationID></Invoice>
        XML
        expect(sch_validate(doc)).to eq([[message], []])
      end

      it 'still validates the document without DOCTYPE' do
        expect(sch_validate(fixture)).to eq([[], []])
      end
    end

    describe '#sch_validate!' do
      it 'raises the refusal' do
        doc = with_doctype(fixture, '<!DOCTYPE x>')
        expect { sch_validate!(doc) }.to raise_error(Sch::Validator::ValidationError, message)
      end
    end

    describe '#sch_validate_with_schematron_linked' do
      it 'pairs the refusal with the first schematron' do
        doc = with_doctype(fixture, '<!DOCTYPE x>')
        expect(sch_validate_with_schematron_linked(doc)).to eq([[['FACTUR-X_EXTENDED_V1.09.2.sch', message]], []])
      end

      it 'pairs the refusal with the first of the schematrons given' do
        doc = with_doctype(fixture, '<!DOCTYPE x>')
        result = sch_validate_with_schematron_linked(doc, nil, %w(first.sch second.sch))
        expect(result).to eq([[['first.sch', message]], []])
      end

      it 'returns no error when there is no schematron to run' do
        doc = with_doctype(fixture, '<!DOCTYPE x>')
        expect(sch_validate_with_schematron_linked(doc, nil, [])).to eq([[], []])
      end
    end
  end
end
