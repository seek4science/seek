module RoCrateHandling
  extend ActiveSupport::Concern

  private

  def send_ro_crate(path, filename)
    send_file(path, filename: filename, type: 'application/zip', disposition: 'inline')
  end
end
