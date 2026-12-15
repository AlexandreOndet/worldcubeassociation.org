# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Database Endpoints' do
  describe 'export' do
    describe 'v1 paths' do
      context 'before 2026-01-16' do
        before { travel_to Time.new(2026, 1, 15) }

        it 'returns SQL link before 2026-01-16' do
          get sql_permalink_path
          expect(response).to have_http_status(:moved_permanently)
          expect(response.location).to eq("https://exports.worldcubeassociation.org/WCA_export_v1_329_20251125T000000Z.sql.zip")
        end

        it 'returns TSV link before 2026-01-16' do
          get tsv_permalink_path
          expect(response).to have_http_status(:moved_permanently)
          expect(response.location).to eq("https://exports.worldcubeassociation.org/WCA_export_v1_329_20251125T000000Z.tsv.zip")
        end
      end

      context 'on 2026-01-16' do
        before { travel_to Time.new(2026, 1, 16) }

        it 'SQL link returns 410 on and after 2026-01-16' do
          get sql_permalink_path
          expect(response).to have_http_status(:gone)
          expect(response.location).to be_nil
        end

        it 'TSV link returns 410 on and after 2026-01-16' do
          get tsv_permalink_path
          expect(response).to have_http_status(:gone)
          expect(response.location).to be_nil
        end
      end
    end

    describe 'payload_export_permalink' do
      it 'redirects to the Payload CMS dump' do
        get payload_export_permalink_path
        expect(response).to have_http_status(:moved_permanently)
        expect(response.location).to eq("https://exports.worldcubeassociation.org/payload/dump.zip")
      end
    end

    describe 'results_permalink' do
      it "returns 404 error if the requested version doesn't exist" do
        get results_permalink_path(:v99, "sql")
        expect(response).to have_http_status(:not_found)
      end

      it "returns 404 error if requested filetype doesn't exist" do
        get results_permalink_path(:v2, "foo")
        expect(response).to have_http_status(:not_found)
      end

      context 'before 2026-01-16' do
        before { travel_to Time.new(2026, 1, 15) }

        it 'returns v1 SQL' do
          get results_permalink_path(:v1, "sql")
          expect(response).to have_http_status(:moved_permanently)
          expect(response.location).to eq("https://exports.worldcubeassociation.org/WCA_export_v1_329_20251125T000000Z.sql.zip")
        end

        it 'returns v1 TSV' do
          get results_permalink_path(:v1, "tsv")
          expect(response).to have_http_status(:moved_permanently)
          expect(response.location).to eq("https://exports.worldcubeassociation.org/WCA_export_v1_329_20251125T000000Z.tsv.zip")
        end

        it 'returns v2 SQL' do
          get results_permalink_path(:v2, "sql")
          expect(response).to have_http_status(:moved_permanently)
          expect(response.location).to eq("https://exports.worldcubeassociation.org/WCA_export_v2_329_20251125T000000Z.sql.zip")
        end

        it 'returns v2 TSV' do
          get results_permalink_path(:v2, "tsv")
          expect(response).to have_http_status(:moved_permanently)
          expect(response.location).to eq("https://exports.worldcubeassociation.org/WCA_export_v2_329_20251125T000000Z.tsv.zip")
        end
      end

      context 'on 2026-01-16' do
        before { travel_to Time.new(2026, 1, 16) }

        it 'v1 SQL link returns 410 on and after 2026-01-16' do
          get results_permalink_path(:v1, "sql")
          expect(response).to have_http_status(:gone)
          expect(response.location).to be_nil
        end

        it 'v1 TSV link returns 410 on and after 2026-01-16' do
          get results_permalink_path(:v1, "tsv")
          expect(response).to have_http_status(:gone)
          expect(response.location).to be_nil
        end

        it 'returns v2 SQL' do
          get results_permalink_path(:v2, "sql")
          expect(response).to have_http_status(:moved_permanently)
          expect(response.location).to eq("https://exports.worldcubeassociation.org/WCA_export_v2_329_20251125T000000Z.sql.zip")
        end

        it 'returns v2 TSV' do
          get results_permalink_path(:v2, "tsv")
          expect(response).to have_http_status(:moved_permanently)
          expect(response.location).to eq("https://exports.worldcubeassociation.org/WCA_export_v2_329_20251125T000000Z.tsv.zip")
        end
      end
    end
  end

  describe 'database query' do
    let(:user) { create(:user) }
    let(:lambda_client) { Aws::Lambda::Client.new(stub_responses: true) }

    before do
      allow(Aws::ECSCredentials).to receive(:new)
      allow(EnvConfig).to receive(:DATABASE_QUERY_LAMBDA).and_return('wca-database-query')
      allow(Aws::Lambda::Client).to receive(:new).and_return(lambda_client)
    end

    def stub_lambda(status, body)
      lambda_client.stub_responses(:invoke, { status_code: 200, payload: StringIO.new({ status: status, body: body }.to_json) })
    end

    it 'sends signed-out visitors to sign in, keeping the query for afterwards' do
      get database_query_path(sqlQuery: 'SELECT 1')
      expect(response).to redirect_to(new_user_session_path)
    end

    it 'refuses to run queries for signed-out visitors' do
      post database_query_path, params: { sqlQuery: 'SELECT 1' }, as: :json
      expect(response).to have_http_status(:unauthorized)
    end

    context 'when signed in' do
      before { sign_in user }

      it 'prefills the page with the query from the link' do
        get database_query_path(sqlQuery: 'SELECT id FROM persons')
        expect(response).to be_successful
        expect(response.body).to include('SELECT id FROM persons')
      end

      it 'returns what the Lambda returns, and sends it only the query parameters' do
        stub_lambda(200, { headers: ['id'], content: [['1']], totalElements: 1, exportDate: '2026-12-09 18:30:00' })

        post database_query_path, params: { sqlQuery: 'SELECT 1 AS id', page: 0, size: 25, admin: true }, as: :json

        expect(response).to have_http_status(:ok)
        expect(response.parsed_body).to eq('headers' => ['id'], 'content' => [['1']], 'totalElements' => 1, 'exportDate' => '2026-12-09 18:30:00')
        payload = JSON.parse(lambda_client.api_requests.last[:params][:payload])
        expect(payload).to eq('sqlQuery' => 'SELECT 1 AS id', 'page' => 0, 'size' => 25)
      end

      it 'passes SQL errors through to the user' do
        stub_lambda(400, { error: "1054: Unknown column 'nope' in 'field list'" })

        post database_query_path, params: { sqlQuery: 'SELECT nope' }, as: :json

        expect(response).to have_http_status(:bad_request)
        expect(response.parsed_body['error']).to eq("1054: Unknown column 'nope' in 'field list'")
      end

      it 'hides Lambda crashes behind a generic error' do
        lambda_client.stub_responses(:invoke, { status_code: 200, function_error: 'Unhandled', payload: StringIO.new('{"errorMessage":"secret detail"}') })

        post database_query_path, params: { sqlQuery: 'SELECT 1' }, as: :json

        expect(response).to have_http_status(:service_unavailable)
        expect(response.body).not_to include('secret detail')
      end

      it 'asks the user to retry when every Lambda slot is busy' do
        lambda_client.stub_responses(:invoke, 'TooManyRequestsException')

        post database_query_path, params: { sqlQuery: 'SELECT 1' }, as: :json

        expect(response).to have_http_status(:service_unavailable)
        expect(response.parsed_body['error']).to start_with('Too many queries are running')
        expect(Rails.cache.exist?("database_query_running/#{user.id}")).to be false
      end

      it 'refuses a second query while one is running, and frees the slot afterwards' do
        Rails.cache.write("database_query_running/#{user.id}", true)
        post database_query_path, params: { sqlQuery: 'SELECT 1' }, as: :json
        expect(response).to have_http_status(:too_many_requests)
        expect(lambda_client.api_requests).to be_empty

        Rails.cache.delete("database_query_running/#{user.id}")
        stub_lambda(200, { headers: [], content: [], totalElements: 0, exportDate: nil })
        post database_query_path, params: { sqlQuery: 'SELECT 1' }, as: :json
        expect(response).to have_http_status(:ok)
        expect(Rails.cache.exist?("database_query_running/#{user.id}")).to be false
      end
    end
  end
end
