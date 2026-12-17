# Helpers for testing that files reached through symlinks in git workflows can't escape the repository/crate.
module GitSymlinkTestHelper
  # A file outside of any crate/repository, that must never be readable through one.
  def with_outside_secret
    Dir.mktmpdir do |dir|
      secret = File.join(dir, 'secret.txt')
      File.write(secret, 'TOP SECRET')
      yield secret
    end
  end

  # Commit a symlink at `path` pointing to `target` (Rugged creates real symlinks when checking it out).
  def add_git_symlink(git_version, path, target)
    commit = git_version.send(:perform_commit, "Add symlink #{path}") do |index|
      index.add(path: path, oid: git_version.git_base.write(target, :blob), mode: 0o120000)
    end
    git_version.update_column(:commit, commit)
  end

  def add_git_file(git_version, path, content)
    git_version.update_column(:commit, git_version.add_file(path, StringIO.new(content)))
  end

  # Minimal Workflow RO-Crate metadata with `concat_two_files.ga` as the main workflow and optionally a diagram.
  def symlink_test_crate(image: nil)
    main = { '@id' => 'concat_two_files.ga', '@type' => ['File', 'SoftwareSourceCode', 'ComputationalWorkflow'],
             'programmingLanguage' => { '@id' => '#galaxy' } }
    graph = [
      { '@id' => 'ro-crate-metadata.json', '@type' => 'CreativeWork', 'about' => { '@id' => './' },
        'conformsTo' => { '@id' => 'https://w3id.org/ro/crate/1.1' } },
      { '@id' => './', '@type' => 'Dataset', 'name' => 'Symlink test', 'mainEntity' => { '@id' => main['@id'] },
        'hasPart' => [{ '@id' => main['@id'] }] },
      main,
      { '@id' => '#galaxy', '@type' => 'ComputerLanguage', 'name' => 'Galaxy' }
    ]
    if image
      main['image'] = { '@id' => image }
      graph[1]['hasPart'] << { '@id' => image }
      graph << { '@id' => image, '@type' => ['File', 'ImageObject'] }
    end
    { '@context' => 'https://w3id.org/ro/crate/1.1/context', '@graph' => graph }
  end
end
