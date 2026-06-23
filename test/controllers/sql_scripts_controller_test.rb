require "test_helper"

class SqlScriptsControllerTest < ActionDispatch::IntegrationTest
  test "should get new" do
    get sql_scripts_new_url
    assert_response :success
  end

  test "should get create" do
    get sql_scripts_create_url
    assert_response :success
  end
end
