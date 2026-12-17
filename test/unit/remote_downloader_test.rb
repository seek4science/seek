require 'test_helper'

class RemoteDownloaderTest < ActiveSupport::TestCase
  def setup
    stub_request :get, 'mockedlocation.com/a-file.txt'
    @downloader = Seek::RemoteDownloader.new
  end

  test 'caching' do
    res = @downloader.get_remote_data('http://mockedlocation.com/a-file.txt', '', '')
    assert_not_nil res[:data_tmp_path]

    # need to add this to access the private check_from_cache method
    class << @downloader
      def cached_element(url, uname, password)
        check_from_cache url, uname, password
      end
    end

    cached = @downloader.cached_element('http://mockedlocation.com/a-file.txt', '', '')
    assert_not_nil cached
    assert_equal res[:data_tmp_path], cached[:data_tmp_path]
    assert_not_nil cached[:time_stored]
    assert_not_nil cached[:uuid]

    res2 = @downloader.get_remote_data('http://mockedlocation.com/a-file.txt', '', '')
    assert_equal res[:data_tmp_path], res2[:data_tmp_path]
    assert_equal res[:filename], res2[:filename]
    assert_equal res[:content_type], res2[:content_type]
  end

  test 'fetch from http' do
    http_url = 'http://mockedlocation.com/a-file.txt'

    res = @downloader.get_remote_data(http_url)
    assert_not_nil res[:data_tmp_path]
    assert File.exist?(res[:data_tmp_path])
    assert_equal 'a-file.txt', res[:filename]
  end

  test 'error code' do
    url = 'http://mockedlocation.com/404.txt'
    stub_request(:get, url).to_return(status: 404)

    exception = assert_raises(Seek::DownloadException) do
      @downloader.get_remote_data(url)
    end
    assert_match(/404/, exception.message)
  end

  test 'socket error' do
    url = 'http://mockedlocation.com/error.txt'
    stub_request(:get, url).to_raise(SocketError)

    exception = assert_raises(Seek::DownloadException) do
      @downloader.get_remote_data(url)
    end
    assert_match(/couldn't connect/, exception.message)
  end

  test 'timeout' do
    url = 'http://mockedlocation.com/timeout.txt'
    stub_request(:get, url).to_raise(Net::OpenTimeout)

    exception = assert_raises(Seek::DownloadException) do
      @downloader.get_remote_data(url)
    end
    assert_match(/timeout/, exception.message)
  end
end
