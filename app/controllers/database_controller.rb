# frozen_string_literal: true

class DatabaseController < ApplicationController
  before_action :authenticate_user!, only: %i[query run_query]

  if Rails.env.production?
    rate_limit to: 5, within: 1.day, name: "results_export", only: %i[sql_permalink tsv_permalink results_permalink]
    rate_limit to: 5, within: 1.day, name: "dev_export",     only: %i[dev_export_permalink]
    rate_limit to: 5, within: 1.day, name: "payload_export", only: %i[payload_export_permalink]
    rate_limit to: 30, within: 10.minutes, by: -> { current_user.id }, name: "database_query", only: %i[run_query]
  end

  RESULTS_EXPORT_FILE_TYPES = %w[sql tsv].freeze

  def results_export
    flash[:warning] = I18n.t(
      'database.results_export.deprecation_warning',
      old_version: "1",
      deprecation_date: DatabaseDumper::RESULTS_EXPORT_VERSIONS[:v1][:metadata][:end_of_life_date],
      new_version: "2",
    )
    @export_version = DatabaseDumper.current_results_export_version
    @sql_path, @sql_filesize = DbDumpHelper.cached_results_export_info("sql", :v2)
    @tsv_path, @tsv_filesize = DbDumpHelper.cached_results_export_info("tsv", :v2)

    @sql_filename = File.basename(@sql_path)
    @tsv_filename = File.basename(@tsv_path)
  end

  def sql_permalink
    v1_deprecation_date = DatabaseDumper::RESULTS_EXPORT_VERSIONS[:v1][:metadata][:end_of_life_date]
    if Date.today > Date.parse(v1_deprecation_date)
      return render json: {
        error: "gone",
        message: "v1 of the Results Export has been deprecated. Please update to v2 by referring to the README and links at: https://www.worldcubeassociation.org/export/results",
      }, status: :gone
    end

    url, = DbDumpHelper.cached_results_export_info("sql", :v1)
    redirect_to url, status: :moved_permanently, allow_other_host: true
  end

  def tsv_permalink
    v1_deprecation_date = DatabaseDumper::RESULTS_EXPORT_VERSIONS[:v1][:metadata][:end_of_life_date]
    if Date.today > Date.parse(v1_deprecation_date)
      return render json: {
        error: "gone",
        message: "v1 of the Results Export has been deprecated. Please update to v2 by referring to the README and links at: https://www.worldcubeassociation.org/export/results",
      }, status: :gone
    end

    url, = DbDumpHelper.cached_results_export_info("tsv", :v1)
    redirect_to url, status: :moved_permanently, allow_other_host: true
  end

  def results_permalink
    version = params.require(:version).to_sym
    file_type = params.require(:file_type)

    return head :not_found unless DatabaseDumper::RESULTS_EXPORT_VERSIONS.key?(version) && RESULTS_EXPORT_FILE_TYPES.include?(file_type)

    deprecation_date = DatabaseDumper::RESULTS_EXPORT_VERSIONS[version][:metadata][:end_of_life_date]

    if deprecation_date.present? && Date.today > Date.parse(deprecation_date)
      latest_version = DatabaseDumper.current_results_export_version
      return render json: {
        error: "gone",
        message: "#{version} of the Results Export has been deprecated. Please update to #{latest_version} by referring to the README and links at: https://www.worldcubeassociation.org/export/results",
      }, status: :gone
    end

    url, = DbDumpHelper.cached_results_export_info(file_type, version)
    redirect_to url, status: :moved_permanently, allow_other_host: true
  end

  def dev_export_permalink
    redirect_to DbDumpHelper.public_s3_path(DbDumpHelper::DEVELOPER_EXPORT_SQL_PERMALINK), status: :moved_permanently, allow_other_host: true
  end

  def payload_export_permalink
    redirect_to DbDumpHelper.public_s3_path(DbDumpHelper::PAYLOAD_EXPORT_PERMALINK), status: :moved_permanently, allow_other_host: true
  end

  def developer_export
    @rel_download_path = DbDumpHelper.public_s3_path(DbDumpHelper::DEVELOPER_EXPORT_SQL_PERMALINK)
  end

  def query
    @sql_query = params[:sqlQuery]
  end

  def run_query
    # Allow one running query per user, so one user cannot use all of the Lambda's reserved concurrency.
    # The lock expires on its own in case this process dies before the ensure below deletes it.
    lock_key = "database_query_running/#{current_user.id}"
    lock_acquired = Rails.cache.write(lock_key, true, unless_exist: true, expires_in: 2.minutes)
    return render json: { error: "You already have a query running. Wait for it to finish." }, status: :too_many_requests unless lock_acquired

    begin
      response = Aws::Lambda::Client.new(
        region: EnvConfig.AWS_REGION,
        credentials: Aws::ECSCredentials.new,
        # The Lambda can run for up to its own 75 s timeout. Never retry: that would run the same slow query again.
        http_read_timeout: 80,
        retry_limit: 0,
      ).invoke(
        function_name: EnvConfig.DATABASE_QUERY_LAMBDA,
        payload: params.permit(:sqlQuery, :page, :size).to_h.to_json,
      )
      return render json: { error: "The query service failed. Please try again later." }, status: :service_unavailable if response.function_error

      result = JSON.parse(response.payload.read)
      render json: result['body'], status: result['status']
    rescue Aws::Lambda::Errors::TooManyRequestsException
      render json: { error: "Too many queries are running right now. Try again in a minute." }, status: :service_unavailable
    ensure
      Rails.cache.delete(lock_key)
    end
  end

  def self.render_readme(rendering_engine, export_timestamp, version)
    locals = { long_date: export_timestamp, export_version: DatabaseDumper::RESULTS_EXPORT_VERSIONS[version][:version_number] }

    partial_filename = "database/#{version}_public_results_readme"
    if rendering_engine.respond_to?(:render_to_string)
      rendering_engine.render_to_string(partial: partial_filename, formats: :md, locals: locals)
    else
      rendering_engine.render(partial: partial_filename, formats: :md, locals: locals)
    end
  end
end
