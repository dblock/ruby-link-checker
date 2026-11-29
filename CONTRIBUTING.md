# Contributing to ruby-link-checker

This project is the work of [many contributors](https://github.com/dblock/ruby-link-checker/graphs/contributors).

You're encouraged to submit [pull requests](https://github.com/dblock/ruby-link-checker/pulls), [propose features and discuss issues](https://github.com/dblock/ruby-link-checker/issues).

In the examples below, substitute your GitHub username for `contributor` in URLs.

### Fork the Project

Fork the [project on GitHub](https://github.com/dblock/ruby-link-checker) and check out your copy.

```
git clone https://github.com/contributor/ruby-link-checker.git
cd ruby-link-checker
git remote add upstream https://github.com/dblock/ruby-link-checker.git
```

### Bundle Install and Test

Ensure that you can build the project and run tests.

```
bundle install
bundle exec rake
```

## Contribute Code

### Create a Topic Branch

Make sure your fork is up-to-date and create a topic branch for your feature or bug fix.

```
git checkout main
git pull upstream main
git checkout -b my-feature-branch
```

### Write Tests

Try to write a test that reproduces the problem you're trying to fix or describes a feature that you want to build. Add tests to [spec](spec).

We definitely appreciate pull requests that highlight or reproduce a problem, even without a fix.

### Write Code

Implement your feature or bug fix.

Ruby style is enforced with [RuboCop](https://github.com/rubocop/rubocop). Run `bundle exec rubocop` and fix the offenses that it reports, using `bundle exec rubocop -a` to correct them automatically when possible.

Make sure that `bundle exec rake` completes without errors.

### Write Documentation

Document any external behavior in the [README](README.md), keeping its table of contents in sync, and add upgrade instructions for changes in behavior to [UPGRADING](UPGRADING.md).

### Update Changelog

Add a line to [CHANGELOG](CHANGELOG.md) under the `(Next)` release. Don't remove `* Your contribution here.`

Make it look like every other line, including a link to the issue being fixed, your name, and a link to your GitHub account.

### Commit Changes

Make sure git knows your name and email address:

```
git config --global user.name "Your Name"
git config --global user.email "contributor@example.com"
```

Writing good commit logs is important. A commit log should describe what changed and why.

```
git add ...
git commit
```

### Push

```
git push origin my-feature-branch
```

### Make a Pull Request

Go to https://github.com/contributor/ruby-link-checker, select your feature branch, click the 'Pull Request' button, and fill out the form. Pull requests are usually reviewed within a few days.

### Update CHANGELOG Again

Update the [CHANGELOG](CHANGELOG.md) with the pull request number. A typical entry looks as follows.

```
* [#123](https://github.com/dblock/ruby-link-checker/pull/123): Reticulated splines - [@contributor](https://github.com/contributor).
```

Amend your previous commit and force push the changes.

```
git commit --amend
git push origin my-feature-branch --force-with-lease
```

### Rebase

If you've been working on a change for a while, rebase with upstream/main.

```
git fetch upstream
git rebase upstream/main
git push origin my-feature-branch --force-with-lease
```

### Check on Your Pull Request

Go back to your pull request after a few minutes and check its [GitHub Actions](https://github.com/dblock/ruby-link-checker/actions) results. Everything should be green; otherwise, fix the issues and amend your commit as described above. [Danger](https://danger.systems) checks the CHANGELOG and the README table of contents of pull requests; run `bundle exec danger dry_run --base=origin/main` to check them locally.

### Be Patient

It's likely that the nitpicky maintainers will ask you to do more, or to fix seemingly benign problems, before your change is merged. Hang in there!

## Releases

See [RELEASING.md](RELEASING.md) for the manual release workflow and one-time Trusted Publishing setup.

## Thank You

Please do know that we really appreciate and value your time and work. We love you, really.
