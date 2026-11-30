# frozen_string_literal: true

require 'digest'

module Html2rss
  module Web
    ##
    # Fiber-native account snapshot cache.
    #
    # Keeps config reads cheap by materializing one immutable snapshot and
    # exposing narrow lookup helpers for auth and authorization flows.
    module AccountManager
      # Immutable account lookup state.
      #
      # `token_index` is keyed by the SHA256 digest of each token, never the raw token, so lookups
      # hash attacker-controlled input first and no secret is held as a Hash key.
      #
      # @!attribute [r] accounts
      #   @return [Array<Hash{Symbol=>Object}>]
      # @!attribute [r] token_index
      #   @return [Hash{String=>Hash{Symbol=>Object}}] accounts by token digest.
      # @!attribute [r] username_index
      #   @return [Hash{Object=>Hash{Symbol=>Object}}] accounts by username.
      Snapshot = Data.define(:accounts, :token_index, :username_index)
      @snapshot = nil

      class << self
        # Forces account snapshot refresh on next access.
        #
        # @param reason [String]
        # @return [nil]
        def reload!(reason: 'manual')
          # rubocop:disable-next ThreadSafety/ClassInstanceVariable
          @snapshot = nil
          Observability.success('cache.lifecycle', component: 'account_manager', event: 'reload', reason:)
          nil
        end

        # @param token [String, nil]
        # @return [Hash{Symbol=>Object}, nil]
        def get_account(token)
          case token
          in String then snapshot.token_index[digest(token)]
          else nil
          end
        end

        # @return [Array<Hash{Symbol=>Object}>]
        def accounts
          snapshot.accounts
        end

        # @param username [String, nil]
        # @return [Hash{Symbol=>Object}, nil]
        def get_account_by_username(username)
          return nil unless username

          snapshot.username_index[username]
        end

        private

        # @param token [String]
        # @return [String]
        def digest(token) = Digest::SHA256.hexdigest(token)

        # @return [Snapshot]
        def snapshot
          # rubocop:disable-next ThreadSafety/ClassInstanceVariable
          @snapshot ||= build_snapshot
        end

        # @return [Snapshot]
        def build_snapshot
          accounts = normalized_accounts(LocalConfig.global.dig(:auth, :accounts))
          Observability.success('cache.lifecycle', component: 'account_manager', event: 'build',
                                                   accounts_count: accounts.length)
          Snapshot.new(accounts:, token_index: index_by_token_digest(accounts),
                       username_index: accounts.to_h { [it[:username], it] }.freeze)
        end

        # @param raw_accounts [Array<Hash>, nil]
        # @return [Array<Hash{Symbol=>Object}>]
        def normalized_accounts(raw_accounts)
          Array(raw_accounts).map { |account| account.transform_keys(&:to_sym).freeze }.freeze
        end

        # @param accounts [Array<Hash{Symbol=>Object}>]
        # @return [Hash{String=>Hash{Symbol=>Object}}] accounts with a String token, keyed by token digest.
        def index_by_token_digest(accounts)
          accounts.filter_map do |account|
            case account
            in { token: String => token } then [digest(token), account]
            else nil
            end
          end.to_h.freeze
        end
      end
    end
  end
end
