# frozen_string_literal: true

require_relative "../model/spec_helper"

RSpec.describe Prog::FetchExchangeRate do
  subject(:prog) { described_class.new(Strand.new(prog: "FetchExchangeRate")) }

  let(:url) { described_class::ECB_RATES_URL }
  let(:rates_xml) {
    <<~XML
      <?xml version="1.0" encoding="UTF-8"?>
      <gesmes:Envelope xmlns:gesmes="http://www.gesmes.org/xml/2002-08-01" xmlns="http://www.ecb.int/vocabulary/2002-08-01/eurofxref">
        <gesmes:subject>Reference rates</gesmes:subject>
        <Cube>
          <Cube time='2026-12-29'>
            <Cube currency='USD' rate='1.0662'/>
            <Cube currency='JPY' rate='173.57'/>
          </Cube>
        </Cube>
      </gesmes:Envelope>
    XML
  }

  describe "#wait" do
    it "saves the USD to EUR rate of the day" do
      stub_request(:get, url).to_return(status: 200, body: rates_xml)
      expect { prog.wait }.to nap(6 * 60 * 60)
      expect(DB[:exchange_rate].select_map([:date, :usd_to_eur])).to eq [[Date.new(2026, 12, 29), BigDecimal("0.9379")]]
    end

    it "keeps the saved rate of the day" do
      DB[:exchange_rate].insert(date: Date.new(2026, 12, 29), usd_to_eur: BigDecimal("0.95"))
      stub_request(:get, url).to_return(status: 200, body: rates_xml)
      expect { prog.wait }.to nap(6 * 60 * 60)
      expect(DB[:exchange_rate].select_map(:usd_to_eur)).to eq [BigDecimal("0.95")]
    end

    it "naps an hour if the request fails" do
      stub_request(:get, url).to_return(status: 503)
      expect(Clog).to receive(:emit).with("Exchange rate not fetched", instance_of(Hash)).and_call_original
      expect { prog.wait }.to nap(60 * 60)
      expect(DB[:exchange_rate].count).to eq 0
    end

    it "naps an hour if the response has no USD rate" do
      stub_request(:get, url).to_return(status: 200, body: rates_xml.sub("USD", "GBP"))
      expect(Clog).to receive(:emit).with("Exchange rate not found", instance_of(Hash)).and_call_original
      expect { prog.wait }.to nap(60 * 60)
      expect(DB[:exchange_rate].count).to eq 0
    end
  end
end
