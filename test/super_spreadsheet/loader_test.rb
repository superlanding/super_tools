require "test_helper"
require "action_controller"
require "tmpdir"

class SuperSpreadsheetLoaderTest < Minitest::Spec

  def parse(path)
    spreadsheet = SuperSpreadsheet::Loader.new "test/support/spreadsheet/#{path}"
    spreadsheet.call
    spreadsheet
  end

  describe "SuperSpreadsheet::Loader" do

    should "have attr_accessor :file_path" do
      spreadsheet = SuperSpreadsheet::Loader.new ""
      assert spreadsheet.respond_to? :file_path
      assert spreadsheet.respond_to? :file_path=
    end

    should "handle invalid file extension" do
      spreadsheet = parse "file.lol"
      assert spreadsheet.errors[:file], "File 檔案格式錯誤"
    end

    should "handle empty csv file" do
      spreadsheet = parse "empty.csv"
      assert spreadsheet.errors[:file], "檔案內容錯誤，空白檔案"
    end

    ["utf8.csv", "big5.csv", "big5-hkscs.csv"].each do |file|
      should "parse #{file}" do
        spreadsheet = parse file
        assert_equal spreadsheet.rows, [["姓名", "電話"], ["許功蓋", "0912-333-456"]]
      end
    end

    should "parse utf8-bom.csv" do
      spreadsheet = parse "utf8-bom.csv"
      # csv parser 會保留 BOM 在第一個 row
      assert_equal spreadsheet.rows, [["\uFEFF姓名", "電話"], ["許功蓋", "0912-333-456"]]
    end

    ["utf8.xlsx", "utf8.xls"].each do |file|
      # excel 檔案會自動將 float 轉 integer
      should "parse #{file}" do
        spreadsheet = parse file
        assert_equal spreadsheet.rows, [["姓名", "電話", "pi"], ["許功蓋", "0912-333-456", 3]]
      end
    end

    describe "格式錯的 Excel 檔" do
      def with_file(name, content)
        Dir.mktmpdir do |dir|
          path = File.join(dir, name)
          File.binwrite(path, content)
          yield path
        end
      end

      def assert_rejected(path)
        loader = SuperSpreadsheet::Loader.new path
        result = loader.call
        assert_equal false, loader.rows
        assert_includes loader.errors[:file], "檔案格式錯誤"
        refute result, "格式錯誤的檔案不該回傳資料"
      end

      ["xls", "xlsx"].each do |ext|
        should "改副檔名的文字檔 .#{ext} 報格式錯誤" do
          with_file("fake.#{ext}", "姓名,電話\n許功蓋,0912-333-456\n") { |path| assert_rejected path }
        end

        should "空的 .#{ext} 報格式錯誤" do
          with_file("empty.#{ext}", "") { |path| assert_rejected path }
        end

        should "截斷的 .#{ext} 報格式錯誤" do
          content = File.binread("test/support/spreadsheet/utf8.#{ext}")
          with_file("truncated.#{ext}", content.byteslice(0, 100)) { |path| assert_rejected path }
        end
      end

      should "把 .xlsx 內容改成 .xls 副檔名報格式錯誤" do
        with_file("swapped.xls", File.binread("test/support/spreadsheet/utf8.xlsx")) { |path| assert_rejected path }
      end

      should "把 .xls 內容改成 .xlsx 副檔名報格式錯誤" do
        with_file("swapped.xlsx", File.binread("test/support/spreadsheet/utf8.xls")) { |path| assert_rejected path }
      end
    end

    should "呼叫 .xlsx 與 .xls 都成功而且沒有錯誤" do
      ["utf8.xlsx", "utf8.xls"].each do |file|
        spreadsheet = SuperSpreadsheet::Loader.new "test/support/spreadsheet/#{file}"
        assert spreadsheet.call, "#{file} 應該呼叫成功"
        assert_empty spreadsheet.errors[:file]
      end
    end

  end

end
