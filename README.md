# Decentralized Job Board with Milestone Escrow & Arbitration

This project implements a decentralized job board smart contract for the Stacks blockchain, enabling trustless collaboration between clients and freelancers with milestone-based escrow and community arbitration.

## Features
- **Job Posting**: Clients can post jobs with a budget, deadline, and milestone structure.
- **Bidding & Assignment**: Freelancers bid on jobs; clients select a freelancer to assign the job.
- **Escrow & Milestones**: Clients fund the job in STX. Payments are released per milestone, either by client approval or automatically after a timeout.
- **Dispute Resolution**: Either party can open a dispute. Registered arbitrators vote to resolve disputes, and the majority decision is enforced.
- **Arbitrator Incentives**: Arbitrators stake STX to participate and earn fees for each resolved dispute.
- **Protocol Fees**: A small protocol fee is taken from payouts.

## Key Data Structures
- `jobs`: Stores job details (client, title, description, budget, milestones, assignee, etc.).
- `bids`: Tracks freelancer bids for each job.
- `disputes`: Manages dispute cases and arbitration votes.
- `arbitrators`: List of registered arbitrators and their stakes.

## Error Handling
The contract uses clear error codes for robust checks, such as unauthorized actions, insufficient funds, or invalid state transitions.

## Usage
1. **Post a Job**: Client creates a job specifying budget, deadline, and milestones.
2. **Fund Escrow**: Client funds the job escrow in STX.
3. **Bid & Assignment**: Freelancers bid; client assigns the job to a chosen freelancer.
4. **Milestone Completion**: Freelancer completes milestones; client approves or disputes releases.
5. **Dispute & Arbitration**: Disputes are resolved by arbitrators who vote on the outcome.
6. **Payouts**: Funds are released to the freelancer or returned to the client based on milestone completion and dispute outcomes.


## Testing
- Tests are located in the `tests/` directory and can be run with Clarinet or the provided npm scripts.

## File Structure
- `contracts/JobPool.clar`: Main smart contract
- `tests/JobPool.test.ts`: Contract tests
- `settings/`: Network configuration files

## License
MIT
