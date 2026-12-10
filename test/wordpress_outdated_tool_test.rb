module WritersBase
  class WordpressOutdatedToolTest < TestCase
    OFFERS = ['7.1.2', '7.1.2', '7.0.6', '6.9.9'].map {|v| Gem::Version.new(v)}.freeze

    def setup
      @tool = Tool.create('wordpress_outdated')
      @dir = Dir.mktmpdir
      FileUtils.mkdir_p(File.join(@dir, 'wp-includes'))
      @tool.define_singleton_method(:latest_versions) {|_installed| OFFERS}
    end

    def teardown
      FileUtils.rm_rf(@dir)
    end

    def install(version)
      File.write(File.join(@dir, 'wp-includes/version.php'), "<?php\n$wp_version = '#{version}';\n")
      config['/wordpress_outdated/dirs'] = [@dir]
    end

    # ⚠ 導入版を version で渡す（Codex P1）。応答の中身は渡した版で変わる
    def test_query_has_installed_version
      queries = []
      http = Object.new
      http.define_singleton_method(:get) do |_uri, options|
        queries.push(options[:query])
        return Struct.new(:body).new({offers: [{current: '7.0.6'}]}.to_json)
      end
      @tool.define_singleton_method(:http) {http}
      @tool.singleton_class.send(:remove_method, :latest_versions)

      assert_equal([Gem::Version.new('7.0.6')], @tool.send(:latest_versions, Gem::Version.new('7.0.3')))
      assert_equal([{version: '7.0.3'}], queries)
    end

    def test_description
      assert_kind_of(String, @tool.description)
    end

    # WordPress の無いノードでは API も引かずに黙って終わる
    def test_without_dirs
      config['/wordpress_outdated/dirs'] = []
      @tool.define_singleton_method(:latest_versions) {|_installed| raise 'API を引いてはいけない'}

      assert_equal('', @tool.exec)
      assert_nil(@tool.alert)
    end

    def test_up_to_date
      install('7.1.2')

      assert_equal('', @tool.exec)
      assert_nil(@tool.alert)
      assert_equal('OK', @tool.status_message)
    end

    # 🔴 自動更新が当たっていなければ heartbeat を down にする（#141 の口）
    def test_outdated
      install('7.1.1')

      assert_equal("WordPress が古い（#{@dir}: 導入 7.1.1 / 最新 7.1.2）", @tool.exec)
      assert_equal("WordPress が古い（#{@dir}: 導入 7.1.1 / 最新 7.1.2）", @tool.alert)
      assert_false(@tool.failed?)
    end

    # 比べるのは同じブランチの最新。7.0 系の最新なら、7.1 が出ていても古くない
    def test_older_branch_up_to_date
      install('7.0.6')

      assert_equal('', @tool.exec)
      assert_equal('OK 新しい系 7.1.2 あり', @tool.status_message)
    end

    # 🔴 新しい系が出たあと、同じ系の最新に載っていれば API は新しい系だけを返す（#237）。
    # 古いとは言わず、up の msg で新しい系を知らせる
    def test_only_newer_branch_offered
      install('7.1.5')
      @tool.define_singleton_method(:latest_versions) do |_installed|
        ['7.2', '7.2'].map {|v| Gem::Version.new(v)}
      end

      assert_equal('', @tool.exec)
      assert_nil(@tool.alert)
      assert_false(@tool.failed?)
      assert_equal('OK 新しい系 7.2 あり', @tool.status_message)
    end

    # 同じ系に新しい版があれば、新しい系が出ていても古いと言う
    def test_outdated_with_newer_branch
      install('7.1.4')
      @tool.define_singleton_method(:latest_versions) do |_installed|
        ['7.2', '7.1.5'].map {|v| Gem::Version.new(v)}
      end
      @tool.exec

      assert_equal("WordPress が古い（#{@dir}: 導入 7.1.4 / 最新 7.1.5）", @tool.alert)
      assert_equal('OK 新しい系 7.2 あり', @tool.status_message)
    end

    # ⚠ 候補が 1 件も無いときは判定できない
    def test_no_offers
      install('7.1.5')
      @tool.define_singleton_method(:latest_versions) {|_installed| []}

      assert_raise(RuntimeError) {@tool.exec}
    end

    def test_older_branch_outdated
      install('7.0.5')

      assert_match(/最新 7\.0\.6/, @tool.exec)
    end

    # ⚠⚠ 読めなければ「最新」へ倒さない（#63 / #122 と同じ型）
    def test_missing_version_file
      config['/wordpress_outdated/dirs'] = [@dir]

      assert_raise(RuntimeError) {@tool.exec}
    end

    def test_unreadable_version
      File.write(File.join(@dir, 'wp-includes/version.php'), "<?php\n")
      config['/wordpress_outdated/dirs'] = [@dir]

      assert_raise(RuntimeError) {@tool.exec}
    end

    # ⚠ 同じ系の候補が無く、古い系しか返らなければ判定できない。黙らず例外にする
    def test_only_older_branch_offered
      install('7.3.1')

      assert_raise(RuntimeError) {@tool.exec}
    end

    # 2 系以上離れていても、同じ系の最新に載っていれば古いとは言わない（7.0.9 の実測は 7.2 と 7.1.5）
    def test_two_branches_behind
      install('7.0.9')
      @tool.define_singleton_method(:latest_versions) do |_installed|
        ['7.2', '7.2', '7.1.5'].map {|v| Gem::Version.new(v)}
      end

      assert_equal('', @tool.exec)
      assert_equal('OK 新しい系 7.2 あり', @tool.status_message)
    end
  end
end
