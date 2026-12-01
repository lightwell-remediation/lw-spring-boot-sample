// Self-hosted Renovate config. Repository rules stay in renovate.json.
// Credentials are read here because renovate.json cannot evaluate environment variables.
const hostRules = [];

if (process.env.RENOVATE_LW_USERNAME && process.env.RENOVATE_LW_PASSWORD) {
  hostRules.push({
    hostType: 'maven',
    matchHost: 'packages.redhat.com',
    username: process.env.RENOVATE_LW_USERNAME,
    password: process.env.RENOVATE_LW_PASSWORD,
  });
}

module.exports = {
  hostRules,
  secrets: {
    RENOVATE_LW_USERNAME: process.env.RENOVATE_LW_USERNAME,
    RENOVATE_LW_PASSWORD: process.env.RENOVATE_LW_PASSWORD,
  }
};
