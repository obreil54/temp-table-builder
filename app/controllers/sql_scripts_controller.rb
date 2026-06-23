require "roo"
require "json"
require "base64"
require "csv"

class SqlScriptsController < ApplicationController
  SQL_DATATYPES = [
    "varchar(50)",
    "varchar(100)",
    "varchar(255)",
    "int",
    "decimal(18,2)",
    "datetime",
    "bit"
  ]

  def new
  end

  def preview
    @datatypes = SQL_DATATYPES

    uploaded_file = params[:file]

    if uploaded_file.blank?
      @error = "Upload a file first."
      return render :new, status: :unprocessable_entity
    end

    if uploaded_file.original_filename.downcase.end_with?(".csv")
      csv_data = read_csv_file(uploaded_file.path)
      @headers = csv_data[:headers]
      @rows = csv_data[:rows]
    else
      spreadsheet = Roo::Spreadsheet.open(uploaded_file.path)
      @headers = spreadsheet.row(1).map(&:to_s)
      @rows = spreadsheet_rows(spreadsheet)
    end

    @encoded_rows = Base64.strict_encode64(@rows.to_json)

    render :new
  rescue => e
    @error = e.message
    @headers = nil
    @rows = nil
    @encoded_rows = nil
    @datatypes = SQL_DATATYPES
    render :new, status: :unprocessable_entity
  end

  def generate
    table_name = normalise_temp_table_name(params[:table_name])
    rows = JSON.parse(Base64.decode64(params[:rows]))
    columns = build_columns_from_params(params[:columns])

    if table_name.blank? || columns.empty?
      @error = "Add a temp table name and map at least one column."
      return render :new, status: :unprocessable_entity
    end

    @sql_script = build_sql_script(table_name, columns, rows)
    render :new
  rescue => e
    @error = e.message
    render :new, status: :unprocessable_entity
  end

  private

  def build_columns_from_params(columns_params)
    columns_params.to_unsafe_h.values.map do |column|
      next if column["include"] != "1"

      {
        index: column["index"].to_i,
        name: sanitise_column_name(column["name"]),
        datatype: column["datatype"]
      }
    end.compact
  end

  def sanitise_column_name(name)
    name.to_s.strip.gsub(/[^a-zA-Z0-9_]/, "_")
  end

  def normalise_temp_table_name(name)
    clean = name.to_s.strip.delete_prefix("#")
    return "" if clean.blank?

    "##{clean.gsub(/[^a-zA-Z0-9_]/, "")}"
  end

  def build_sql_script(table_name, columns, rows)
    warnings = []

    column_sql = columns.map do |column|
      "\t#{column[:name]} #{column[:datatype]}"
    end.join(",\n")

    values_sql = rows.each_with_index.map do |row, row_index|
      formatted_values = columns.map do |column|
        value = row[column[:index]]

        sql_value(
          value,
          column[:datatype],
          column[:name],
          row_index + 2,
          warnings
        )
      end.join(", ")

      "(#{formatted_values})"
    end.join(",\n")

    warning_sql =
      if warnings.any?
        "-- WARNINGS:\n" + warnings.map { |warning| "-- #{warning}" }.join("\n") + "\n\n"
      else
        ""
      end

    <<~SQL
      #{warning_sql}-- 1. Create the temp table
      drop table if exists #{table_name}

      create table #{table_name}
      (
      #{column_sql}
      )

      insert into #{table_name}
      values
      #{values_sql}
    SQL
  end

  def sql_value(value, datatype, column_name, row_number, warnings)
    return "null" if value.blank?

    datatype = datatype.downcase
    raw_value = value.to_s.strip

    if datatype.include?("int")
      if raw_value.match?(/\A\d+(\.0)?\z/)
        raw_value.to_f.to_i.to_s
      else
        warnings << "Row #{row_number}, column #{column_name}: #{raw_value.inspect} could not be converted to INT. Set to NULL."
        "null"
      end
    elsif datatype.include?("decimal") || datatype.include?("numeric") || datatype.include?("float") || datatype.include?("money")
      begin
        Float(raw_value).to_s
      rescue
        warnings << "Row #{row_number}, column #{column_name}: #{raw_value.inspect} could not be converted to #{datatype.upcase}. Set to NULL."
        "null"
      end
    else
      "'#{raw_value.gsub("'", "''")}'"
    end
  end

  def suggested_datatype(header)
    name = header.to_s.downcase

    return "int" if name.include?("id") || name.include?("vintage") || name.include?("year")
    return "datetime" if name.include?("date")

    "varchar(100)"
  end
  helper_method :suggested_datatype

  def spreadsheet_rows(spreadsheet)
    if spreadsheet.is_a?(Roo::CSV)
      rows = []

      2.upto(spreadsheet.last_row) do |i|
        rows << spreadsheet.row(i)
      end

      rows.reject { |row| row.all?(&:blank?) }
    else
      spreadsheet.each_row_streaming(offset: 1).map do |row|
        row.map { |cell| cell&.value }
      end.reject { |row| row.all?(&:blank?) }
    end
  end

  def read_csv_file(path)
    content = File.read(path, mode: "rb")
    content = content.encode("UTF-8", "Windows-1252", invalid: :replace, undef: :replace, replace: "")

    rows = CSV.parse(content, headers: true)

    {
      headers: rows.headers.map { |header| clean_text(header) },
      rows: rows.map { |row| row.fields.map { |field| clean_text(field) } }
    }
  end

  def clean_text(value)
    return nil if value.nil?

    value.to_s
        .encode("UTF-8", invalid: :replace, undef: :replace, replace: "")
        .delete_prefix("\uFEFF")
        .gsub("ï»¿", "")
        .strip
  end

  def safe_column_name(header)
  header.to_s
        .encode("UTF-8", invalid: :replace, undef: :replace, replace: "")
        .parameterize
        .underscore
end

helper_method :safe_column_name
end