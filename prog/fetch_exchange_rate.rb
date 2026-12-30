# frozen_string_literal: true

require "excon"
require "nokogiri"

class Prog::FetchExchangeRate < Prog::Base
  ECB_RATES_URL = "https://www.ecb.europa.eu/stats/eurofxref/eurofxref-daily.xml"

  label def wait
    begin
      response = Excon.get(ECB_RATES_URL, expects: 200, connect_timeout: 10, read_timeout: 10, write_timeout: 10)
    rescue Excon::Error => e
      Clog.emit("Exchange rate not fetched", {exchange_rate_not_fetched: {message: e.message}})
      nap 60 * 60
    end

    unless (day = Nokogiri::XML(response.body).at_xpath("//*[@time][*[@currency='USD']]"))
      Clog.emit("Exchange rate not found", {exchange_rate_not_found: {body: response.body}})
      nap 60 * 60
    end

    usd_per_eur = BigDecimal(day.at_xpath("*[@currency='USD']")["rate"])
    DB[:exchange_rate].insert_conflict.insert(date: Date.iso8601(day["time"]), usd_to_eur: (1 / usd_per_eur).round(4))
    nap 6 * 60 * 60
  end
end
