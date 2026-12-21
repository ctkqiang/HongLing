# frozen_string_literal: true

require "test_helper"

class MalaysiaServicesTest < Minitest::Test
  def test_mykad_normalisation_and_offline_parsing
    seed = HongLing::Models::Seed.new(ic: "900808-01-1235")
    assert_equal "900808011235", seed.ic
    assert_equal "ic=900808011235", seed.summary
    restored = HongLing::Models::Seed.from_h(seed.to_h)
    assert_equal seed.ic, restored.ic
    error = assert_raises(HongLing::InvalidSeedError) { HongLing::Models::Seed.new(ic: "12345") }
    assert_equal :ic, error.field

    info = HongLing::Services::Malaysia.parse_mykad("900808-01-1235", today: Date.new(2026, 12, 21))
    assert_equal "1990-08-08", info["birthday"]
    assert_equal "Johor", info["state"]
    assert_equal "柔佛", info["state_zh"]
    assert_equal "male", info["gender"]
    assert_equal "1235", info["identifier"]

    female = HongLing::Services::Malaysia.parse_mykad("000229141234", today: Date.new(2026, 12, 21))
    assert_equal "2000-02-29", female["birthday"]
    assert_equal "Kuala Lumpur Federal Territory", female["state"]
    assert_equal "female", female["gender"]

    assert_nil HongLing::Services::Malaysia.parse_mykad("991332011234")
    assert_nil HongLing::Services::Malaysia.parse_mykad("123")
  end

  def test_ssm_entity_type_mapping
    info = HongLing::Services::Malaysia.parse_ssm("202001012345")
    assert_equal "202001012345", info["ssm_number"]
    assert_equal "01", info["entity_code"]
    assert_equal "Local Company", info["entity_type"]
    assert_equal "本地公司", info["entity_type_zh"]
    assert_equal true, info["known_entity"]

    assert_equal "Business Entity", HongLing::Services::Malaysia.parse_ssm("2020-03-012345")["entity_type"]
    assert_equal false, HongLing::Services::Malaysia.parse_ssm("202099012345")["known_entity"]
    assert_nil HongLing::Services::Malaysia.parse_ssm("12345")
  end
end

class MalaysiaCollectorsTest < Minitest::Test
  def html_response(body, status: 200, url: "https://example.test/", headers: {})
    http_response(status: status, body: body, url: url, headers: { "content-type" => "text/html; charset=utf-8" }.merge(headers))
  end

  def test_registry_exposes_malaysia_collectors_under_malaysia_category
    registry = HongLing::Collectors::Registry.build_default
    names = registry.for_category("malaysia").map(&:name)
    assert_equal %w[my_semak_mule my_mykad my_sspi my_sprm my_wanted my_ecourt my_ssm my_company my_bnm], names
    assert_includes HongLing::Collectors::CATEGORIES, "malaysia"
    assert_equal %i[ic], registry.find("my_mykad").inputs
    assert_equal %i[phone org], registry.find("my_semak_mule").inputs
    assert_equal %i[org], registry.find("my_ssm").inputs
  end

  def test_mykad_collector_is_offline_and_returns_localised_summary
    collector = HongLing::Collectors::Malaysia::MyKad.new
    http = FakeHttp.new { |_m, _url, _b| raise "mykad must not access the network" }
    result = result_from(collector, { type: :ic, value: "900808011235" }, http: http, locale: "zh").first
    assert_equal "FOUND", result.status
    assert_equal "mykad_info", result.kind
    assert_includes result.title, "1990-08-08"
    assert_includes result.title, "柔佛"
    assert_equal "男性", result.evidence["gender_zh"]
    assert_equal false, result.raw_meta["probe_performed"]
    assert_empty http.requests

    invalid = result_from(collector, { type: :ic, value: "991332011234" }, http: http).first
    assert_equal "ERROR", invalid.status
    assert_equal "mykad_info", invalid.kind
  end

  def test_ssm_collector_parses_valid_number_and_ignores_company_names
    collector = HongLing::Collectors::Malaysia::Ssm.new
    http = FakeHttp.new { |_m, _url, _b| raise "ssm must not access the network" }
    result = result_from(collector, { type: :org, value: "202001-01-2345" }, http: http).first
    assert_equal "FOUND", result.status
    assert_equal "ssm_entity", result.kind
    assert_includes result.title, "202001012345"
    assert_includes result.title, "Local Company"
    assert_empty result_from(collector, { type: :org, value: "Acme Corp" }, http: http)
  end

  def test_semak_mule_scrapes_public_endpoint_without_api_key
    collector = HongLing::Collectors::Malaysia::SemakMule.new
    requests = []
    fake = FakeHttp.new do |method, url, body, headers|
      requests << [method, url, body, headers]
      payload = JSON.parse(body)
      if payload.dig("data", "telNo") == "01161051865"
        http_response(
          status: 200, url: url, headers: { "content-type" => "application/json" },
          body: JSON.generate({ "status" => 1, "table_header" => ["Tel", "Repot"], "table_data" => [["01161051865", 14]], "count" => 1128 })
        )
      else
        http_response(
          status: 200, url: url, headers: { "content-type" => "application/json" },
          body: JSON.generate({ "status" => 1, "table_header" => ["Tel", "Repot"], "table_data" => [], "count" => 13 })
        )
      end
    end
    found = result_from(collector, { type: :phone, value: "+601161051865" }, http: fake).first
    assert_equal "FOUND", found.status
    assert_equal "scam_report", found.kind
    assert_equal 14, found.evidence["reported_cases"]
    assert_equal "01161051865", found.evidence["matched_query"]
    assert_equal %w[01161051865 601161051865], found.evidence["queries_tried"]
    assert_equal "POST", requests.first[0]
    assert_equal "https://semakmule.rmp.gov.my/api/mule/get_search_data.php", requests.first[1]
    refute requests.first[3].key?("apikey")
    assert_equal "01161051865", JSON.parse(requests.first[2]).dig("data", "telNo")
    assert_equal 1, requests.length

    empty = FakeHttp.new do |_m, url, _b|
      http_response(
        status: 200, url: url, headers: { "content-type" => "application/json" },
        body: JSON.generate({ "status" => 1, "table_header" => ["Tel", "Repot"], "table_data" => [], "count" => 2 })
      )
    end
    missing = result_from(collector, { type: :phone, value: "+60137397193" }, http: empty).first
    assert_equal "NOT_FOUND", missing.status
    assert_equal "scam_report", missing.kind

    non_json = FakeHttp.new { |_m, url, _b| http_response(status: 200, url: url, body: "<html>maintenance</html>") }
    gated = result_from(collector, { type: :phone, value: "+60137397193" }, http: non_json).first
    assert_equal "GATED_MANUAL", gated.status
    assert_equal "semak_mule_non_json_response", gated.evidence["gate_reason"]
  end

  def test_semak_mule_local_phone_tries_international_variant_too
    collector = HongLing::Collectors::Malaysia::SemakMule.new
    variants = []
    fake = FakeHttp.new do |_m, url, body, _headers|
      variant = JSON.parse(body).dig("data", "telNo")
      variants << variant
      rows = variant == "601161051865" ? [["601161051865", 2]] : []
      http_response(
        status: 200, url: url, headers: { "content-type" => "application/json" },
        body: JSON.generate({ "status" => 1, "table_header" => ["Tel", "Repot"], "table_data" => rows, "count" => 10 })
      )
    end
    found = result_from(collector, { type: :phone, value: "01161051865" }, http: fake).first
    assert_equal "FOUND", found.status
    assert_equal %w[01161051865 601161051865], variants
    assert_equal %w[01161051865 601161051865], found.evidence["queries_tried"]
    assert_equal "601161051865", found.evidence["matched_query"]
    assert_equal 2, found.evidence["reported_cases"]
  end

  def test_semak_mule_company_name_lookup
    collector = HongLing::Collectors::Malaysia::SemakMule.new
    http = FakeHttp.new do |_m, url, body, _headers|
      payload = JSON.parse(body)
      assert_equal "namasyarikat", payload.dig("data", "category")
      assert_equal "Example Scam Sdn Bhd", payload.dig("data", "companyName")
      http_response(
        status: 200, url: url, headers: { "content-type" => "application/json" },
        body: JSON.generate({ "status" => 1, "table_header" => ["Bil", "Tarikh Repot", "Nama Syarikat"], "table_data" => [[1, "2026-01-01", "Example Scam Sdn Bhd"]], "count" => 1 })
      )
    end
    found = result_from(collector, { type: :org, value: "Example Scam Sdn Bhd" }, http: http).first
    assert_equal "FOUND", found.status
    assert_equal 1, found.evidence["records_found"]
    assert_includes found.tags, "company"
  end

  def test_sspi_parses_status_and_degrades_to_gated_on_challenge
    collector = HongLing::Collectors::Malaysia::Sspi.new
    ok_http = FakeHttp.new do |_m, url, body, _h|
      assert_includes body, "txtIcNo=900808011234"
      html_response("<span id=\"lblStatuscode\">Tiada Halangan</span>", url: url)
    end
    result = result_from(collector, { type: :ic, value: "900808011234" }, http: ok_http).first
    assert_equal "FOUND", result.status
    assert_equal "sspi_status", result.kind
    assert_equal true, result.evidence["tiada_halangan"]

    gated_http = FakeHttp.new { |_m, url, _b| html_response("<title>Just a moment...</title>", status: 403, url: url) }
    gated = result_from(collector, { type: :ic, value: "900808011234" }, http: gated_http).first
    assert_equal "GATED_MANUAL", gated.status
    assert_equal "forbidden_or_bot_challenge", gated.evidence["gate_reason"]
  end

  def test_sprm_parses_public_records_and_matches_masked_ic_prefix
    collector = HongLing::Collectors::Malaysia::Sprm.new
    page = <<~HTML
      <div class="col-md-3 div-pesalah" data-key="1">
        <div class="modal-body"><table class="table-custom">
          <tr><td>Tertuduh</td><td>Muhamad bin Ali</td></tr>
          <tr><td>No Pengenalan Diri</td><td>90080801XXXX</td></tr>
          <tr><td>Jawatan</td><td>Lans Koperal</td></tr>
          <tr><td>Kesalahan</td><td>Seksyen 165 Kanun Keseksaan</td></tr>
        </table></div>
      </div>
    HTML
    http = FakeHttp.new { |_m, url, _b| html_response(page, url: url) }
    result = result_from(collector, { type: :ic, value: "900808011234" }, http: http).first
    assert_equal "FOUND", result.status
    assert_equal "sprm_record", result.kind
    assert_equal "Muhamad bin Ali", result.evidence["name"]
    assert_equal "90080801XXXX", result.evidence["ic_masked"]

    none_http = FakeHttp.new { |_m, url, _b| html_response("<html><body>no records</body></html>", url: url) }
    missing = result_from(collector, { type: :ic, value: "900808011234" }, http: none_http).first
    assert_equal "NOT_FOUND", missing.status
  end

  def test_wanted_404_becomes_gated_and_matching_entry_is_found
    collector = HongLing::Collectors::Malaysia::Wanted.new
    missing_http = FakeHttp.new { |_m, url, _b| html_response("not found", status: 404, url: url) }
    gated = result_from(collector, { type: :ic, value: "900808011234" }, http: missing_http).first
    assert_equal "GATED_MANUAL", gated.status
    assert_equal "wanted_page_not_found", gated.evidence["gate_reason"]

    page = '<div class="wanted-person"><h3>900808011234</h3><span class="age">35</span><img src="https://example.test/p.jpg"></div>'
    ok_http = FakeHttp.new { |_m, url, _b| html_response(page, url: url) }
    found = result_from(collector, { type: :ic, value: "900808011234" }, http: ok_http).first
    assert_equal "FOUND", found.status
    assert_equal "wanted_record", found.kind
    assert_includes found.title, "900808011234"
  end

  def test_ecourt_parses_case_records_and_handles_empty_results
    collector = HongLing::Collectors::Malaysia::Ecourt.new
    body = JSON.generate({ "total_results" => 1, "cases" => [
      { "case_number" => "KA1234", "court" => "Kuala Lumpur High Court", "judge" => "Judge A", "date_of_ap" => "2025-01-15" }
    ] })
    http = FakeHttp.new { |_m, url, _b, _h| http_response(status: 200, body: body, url: url, headers: { "content-type" => "application/json" }) }
    found = result_from(collector, { type: :org, value: "Blue Sdn Bhd" }, http: http).first
    assert_equal "FOUND", found.status
    assert_equal "court_case", found.kind
    assert_includes found.title, "KA1234"
    assert_equal "Judge A", found.evidence["judge"]

    empty_http = FakeHttp.new do |_m, url, _b, _h|
      http_response(status: 200, url: url, body: JSON.generate({ "total_results" => 0, "cases" => [] }))
    end
    missing = result_from(collector, { type: :org, value: "Blue Sdn Bhd" }, http: empty_http).first
    assert_equal "NOT_FOUND", missing.status
  end

  def test_company_directory_parses_entries_and_gates_on_unparsed_page
    collector = HongLing::Collectors::Malaysia::Company.new
    page = <<~HTML
      <div><h3>Petronas Dagangan Berhad</h3>
        <span class="item-category">Oil & Gas</span>
        <span class="value">Kuala Lumpur</span>
        <div class="item-web">petronas.com</div>
      </div>
    HTML
    http = FakeHttp.new { |_m, url, _b| html_response(page, url: url) }
    found = result_from(collector, { type: :org, value: "Petronas" }, http: http).first
    assert_equal "FOUND", found.status
    assert_equal "company_listing", found.kind
    assert_equal "Petronas Dagangan Berhad", found.title
    assert_equal "Oil & Gas", found.evidence["category"]

    empty_http = FakeHttp.new { |_m, url, _b| html_response("<html><body><script>app()</script></body></html>", url: url) }
    gated = result_from(collector, { type: :org, value: "Petronas" }, http: empty_http).first
    assert_equal "GATED_MANUAL", gated.status
  end

  def test_bnm_alert_list_gates_cloudflare_and_parses_public_table
    collector = HongLing::Collectors::Malaysia::Bnm.new
    gate_http = FakeHttp.new { |_m, url, _b| html_response("<title>Just a moment...</title>", status: 403, url: url) }
    gated = result_from(collector, { type: :org, value: "Acme Capital" }, http: gate_http).first
    assert_equal "GATED_MANUAL", gated.status
    assert_equal "forbidden_or_bot_challenge", gated.evidence["gate_reason"]

    page = "<table><tbody><tr><td>Acme Capital Sdn Bhd</td><td>acme.test</td><td>2026-01-01</td></tr></tbody></table>"
    http = FakeHttp.new { |_m, url, _b| html_response(page, url: url) }
    found = result_from(collector, { type: :org, value: "Acme Capital" }, http: http).first
    assert_equal "FOUND", found.status
    assert_equal "bnm_alert", found.kind
    assert_includes found.title, "Acme Capital Sdn Bhd"
  end
end

class MalaysiaCliTest < Minitest::Test
  def env_for(dir)
    {
      "HONGLING_CONFIG" => File.join(dir, "config.yaml"),
      "HONGLING_DATA_DIR" => File.join(dir, "data"),
      "HONGLING_LANG" => "en"
    }
  end

  def test_cli_accepts_ic_seed_and_runs_malaysia_offline_parsers
    with_tmpdir do |dir|
      env = env_for(dir)
      out_dir = File.join(dir, "reports")
      status, out, err = capture_cli(
        ["--lang", "en", "--no-color", "scan", "--ic", "900808-01-1235", "--categories", "malaysia",
         "--offline", "--output", "json", "--out-dir", out_dir],
        env: env
      )
      assert_equal 0, status, err
      assert_includes out, "ic=900808011235"
      assert_includes out, "mykad"
      assert_includes out, "1990-08-08"
      reports = Dir[File.join(out_dir, "*.json")]
      assert_equal 1, reports.length
      payload = JSON.parse(File.read(reports.first))
      assert_equal "900808011235", payload.dig("run", "seed", "ic")
      assert_includes payload["next_steps"].map { |step| step["category"] }, "Public Records"
    end
  end

  def test_cli_rejects_invalid_ic_with_usage_exit_code
    with_tmpdir do |dir|
      status, _out, err = capture_cli(
        ["--lang", "en", "--no-color", "scan", "--ic", "12345", "--categories", "malaysia"],
        env: env_for(dir)
      )
      assert_equal 2, status
      assert_includes err, "Invalid ic"
    end
  end
end
