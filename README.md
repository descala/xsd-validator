# Xsd::Validator

Validate XML files with XML Schema Definition (XSD). Based on the great [Nokogiri](https://github.com/sparklemotion/nokogiri) gem.

So far we are focused almost exclusivelly on validate different invoice formats (Facturae, PEPPOL UBL, ...), but we belive that this gem can be of general use. We are open to Pull Requests to support other kinds of XML files.

## Installation

Add this line to your application's Gemfile:

```ruby
gem 'xsd-validator'
```

And then execute:

    $ bundle

Or install it yourself as:

    $ gem install xsd-validator

## Usage

TODO: Write usage instructions here

Schematron validation refuses any document with a DOCTYPE declaration. It returns the error `[B2B-DOCTYPE]` and does not run Saxon. Saxon also runs with DOCTYPE disallowed, so it never loads external entities or DTDs.

## Development

After checking out the repo, run `bin/setup` to install dependencies. Then, run `rake spec` to run the tests. You can also run `bin/console` for an interactive prompt that will allow you to experiment.

To install this gem onto your local machine, run `bundle exec rake install`. To release a new version, update the version number in `version.rb`, and then run `bundle exec rake release`, which will create a git tag for the version, push git commits and tags, and push the `.gem` file to [rubygems.org](https://rubygems.org).

## Contributing

Bug reports and pull requests are welcome on GitHub at https://github.com/descala/xsd-validator. This project is intended to be a safe, welcoming space for collaboration, and contributors are expected to adhere to the [Contributor Covenant](http://contributor-covenant.org) code of conduct.

## License

The gem is available as open source under the terms of the [MIT License](https://opensource.org/licenses/MIT).

## Code of Conduct

Everyone interacting in the Xsd::Validator project’s codebases, issue trackers, chat rooms and mailing lists is expected to follow the [code of conduct](https://github.com/descala/xsd-validator/blob/master/CODE_OF_CONDUCT.md).
